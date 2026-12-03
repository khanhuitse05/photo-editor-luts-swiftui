//
//  MaskControl.swift
//  colorful-room
//
//  "Apply To": limits every edit (LUT included) to the whole photo, the subject or the background.
//  The subject is found with Vision; the affected area is tinted while this control is open.
//

import SwiftUI
import PixelEnginePackage

struct MaskControl: View {

    @Environment(PECtl.self) private var shared

    enum Option: Hashable, CaseIterable {
        case whole, subject, background

        var target: FilterMask.Target? {
            switch self {
            case .whole: return nil
            case .subject: return .subject
            case .background: return .background
            }
        }

        init(_ target: FilterMask.Target?) {
            switch target {
            case nil: self = .whole
            case .subject: self = .subject
            case .background: self = .background
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .whole: return "Whole Photo"
            case .subject: return "Subject"
            case .background: return "Background"
            }
        }
    }

    @State private var selection: Option = .whole
    /// Set while the selection is changed back by code, so it isn't applied again.
    @State private var isSyncing = false

    var body: some View {
        VStack(spacing: 12) {
            Picker("Apply edits to", selection: $selection) {
                ForEach(Option.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .disabled(shared.isPreparingMask)

            Group {
                if shared.isPreparingMask {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Finding the subject…")
                    }
                } else {
                    Text(explanation)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(minHeight: 36)
        }
        .onAppear {
            sync(to: Option(shared.maskTarget))
            shared.showsMaskOverlay = true
        }
        .onDisappear {
            shared.showsMaskOverlay = false
        }
        .onChange(of: selection) { _, option in
            guard !isSyncing else {
                isSyncing = false
                return
            }
            HapticManager.selection()
            Task {
                let applied = await shared.setMaskTarget(option.target)
                if !applied, selection == option {
                    sync(to: Option(shared.maskTarget))
                }
            }
        }
    }

    /// Shows `option` without applying it again.
    private func sync(to option: Option) {
        guard selection != option else { return }
        isSyncing = true
        selection = option
    }

    private var explanation: LocalizedStringKey {
        switch selection {
        case .whole: return "Your LUT and adjustments apply to the whole photo."
        case .subject: return "Edits apply only to the subject (tinted). The background keeps its original look."
        case .background: return "Edits apply only to the background (tinted). The subject keeps its original look."
        }
    }
}
