//
//  colorful_roomApp.swift
//  colorful-room
//
//  Created by Ping9 on 10/10/2021.
//

import SwiftUI

@main
struct colorful_roomApp: App {
    let persistenceController = PersistenceController.shared

    init() {
        MetalDriverCompatibility.install()
        SubjectMasker.install()
        PremiumStore.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .environment(PECtl.shared)
                .environment(Data.shared)
                .tint(Color("accent"))
        }
    }
}
