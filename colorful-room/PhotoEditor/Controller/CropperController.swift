//
//  CropperController.swift
//  colorful-room
//
//  Created by Ping9 on 28/06/2022.
//
import QCropper

@MainActor
final class CropperController {

    private(set) var state: CropperState?

    func setState(_ state: CropperState?) {
        self.state = state
    }
}
