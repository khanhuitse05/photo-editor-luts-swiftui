//
//  AppContent.swift
//  colorful-room
//
//  Created by Ping9 on 26/11/2020.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import Foundation

struct IntroItem: Identifiable {
    let id = UUID()
    let title: String
    let subTitle: String
    let leadingImage: String
    let highlight: String?
}

enum AppContent {

    static let introContent: [IntroItem] = [
        IntroItem(
            title: "One-Tap LUT Filters",
            subTitle: "Cinematic, film and selfie looks, all free",
            leadingImage: "edit-lut",
            highlight: nil
        ),
        IntroItem(
            title: "Selective Color (HSL)",
            subTitle: "Fine-tune each color in your photo",
            leadingImage: "hls",
            highlight: nil
        ),
        IntroItem(
            title: "13 Pro Adjustments",
            subTitle: "Light, color, detail, vignette and more",
            leadingImage: "edit-color",
            highlight: nil
        ),
        IntroItem(
            title: "Recipes & Batch Edit",
            subTitle: "Save your look and apply it to many photos",
            leadingImage: "edit-recipe",
            highlight: nil
        )
    ]
}
