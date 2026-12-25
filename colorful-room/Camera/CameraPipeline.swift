//
//  CameraPipeline.swift
//  colorful-room
//
//  Camera with a live look: frames from `AVCaptureVideoDataOutput` run through the same Core Image
//  chain as photos (at preview size), are rendered into pixel buffers and shown on an
//  `AVSampleBufferDisplayLayer`. Photos are captured at full resolution by `AVCapturePhotoOutput`
//  and graded afterwards with the same look.
//
//  Threading: the session is configured on `sessionQueue`; frames arrive on `videoQueue`. Mutable
//  state shared between them is guarded by `lock`.
//

import Foundation
import AVFoundation
import CoreImage
import CoreMedia
@preconcurrency import PixelEnginePackage

final class CameraPipeline: NSObject, @unchecked Sendable {

    enum SetupError: LocalizedError {
        case noCamera
        case notAuthorized
        case configurationFailed

        var errorDescription: String? {
            switch self {
            case .noCamera: return String(localized: "This device has no camera available.")
            case .notAuthorized: return String(localized: "Allow SnapTune to use the camera in Settings to shoot with a look.")
            case .configurationFailed: return String(localized: "The camera couldn't be started.")
            }
        }
    }

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "snaptune.camera.session")
    private let videoQueue = DispatchQueue(label: "snaptune.camera.video", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()

    private let lock = NSLock()
    private var filters = EditingStack.Edit.Filters()
    private var displayLayer: AVSampleBufferDisplayLayer?
    private var pool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private var input: AVCaptureDeviceInput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var photoDelegates: [Int64: PhotoCaptureDelegate] = [:]

    /// Longest edge of the live preview, in pixels: the look runs on every frame at this size.
    private let previewMaxPixels: CGFloat = 1440

    // MARK: - Setup

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        lock.withLock { displayLayer = layer }
    }

    /// The look applied to the preview (subject masking is skipped: it would need Vision per frame).
    func setLook(_ snapshot: EditSnapshot) {
        let filters = VideoLookRenderer.motionLook(snapshot).makeFilters()
        lock.withLock { self.filters = filters }
    }

    /// Configures the session with `position`'s wide-angle camera and starts it.
    func start(position: AVCaptureDevice.Position) async throws {
        guard await Self.requestAccess() else { throw SetupError.notAuthorized }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    try self.configure(position: position)
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure(position: AVCaptureDevice.Position) throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
            throw SetupError.noCamera
        }
        let newInput: AVCaptureDeviceInput
        do {
            newInput = try AVCaptureDeviceInput(device: device)
        } catch {
            throw SetupError.configurationFailed
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo

        if let input { session.removeInput(input) }
        guard session.canAddInput(newInput) else { throw SetupError.configurationFailed }
        session.addInput(newInput)
        input = newInput

        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            guard session.canAddOutput(videoOutput) else { throw SetupError.configurationFailed }
            session.addOutput(videoOutput)
        }
        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else { throw SetupError.configurationFailed }
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        if let connection = videoOutput.connection(with: .video) {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = position == .front
        }

        // Keep frames and photos level with the horizon as the device rotates.
        rotationObservation = nil
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            self?.sessionQueue.async { self?.applyRotation(angle) }
        }
    }

    private func applyRotation(_ angle: CGFloat) {
        for connection in [videoOutput.connection(with: .video), photoOutput.connection(with: .video)].compactMap({ $0 }) {
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }

    // MARK: - Capture

    /// Takes a full-resolution photo; returns its encoded data (with metadata).
    func capturePhoto() async throws -> Foundation.Data {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                let settings: AVCapturePhotoSettings
                if self.photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.photoQualityPrioritization = .balanced
                let id = settings.uniqueID
                let delegate = PhotoCaptureDelegate { [weak self] result in
                    self?.sessionQueue.async { self?.photoDelegates[id] = nil }
                    continuation.resume(with: result)
                }
                self.photoDelegates[id] = delegate
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }
}

// MARK: - Live preview

extension CameraPipeline: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let (filters, layer) = lock.withLock { (self.filters, self.displayLayer) }
        guard let layer else { return }

        var frame = CIImage(cvPixelBuffer: pixelBuffer)
        let longest = max(frame.extent.width, frame.extent.height)
        if longest > previewMaxPixels {
            let scale = previewMaxPixels / longest
            frame = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        frame = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let output = VideoLookRenderer.render(frame, filters: filters, time: time.seconds)

        let size = CGSize(width: frame.extent.width.rounded(.down), height: frame.extent.height.rounded(.down))
        guard let target = makeOutputBuffer(size: size) else { return }
        sharedContext.render(output, to: target, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))

        guard let sample = Self.makeSampleBuffer(target, time: time) else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    private func makeOutputBuffer(size: CGSize) -> CVPixelBuffer? {
        if pool == nil || poolSize != size {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var newPool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &newPool)
            pool = newPool
            poolSize = size
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    private static func makeSampleBuffer(_ pixelBuffer: CVPixelBuffer, time: CMTime) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pixelBuffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample else { return nil }
        // Show each frame as soon as it's enqueued (the layer has no timebase).
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dictionary,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }
}

// MARK: - Photo delegate

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: (Result<Foundation.Data, Error>) -> Void

    init(completion: @escaping (Result<Foundation.Data, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            completion(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            completion(.success(data))
        } else {
            completion(.failure(CameraPipeline.SetupError.configurationFailed))
        }
    }
}
