//
//  ZrNetMobileApp.swift
//  ZrNetMobile
//
//  Created by chsa911 on 30.01.26.
//

import SwiftUI

@main
struct ZrNetMobileApp: App {
    init() {
        // Simple mint accent for system UI (navigation bar buttons, etc.).
        UINavigationBar.appearance().tintColor = UIColor.systemMint
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(.mint)
        }
    }
}
