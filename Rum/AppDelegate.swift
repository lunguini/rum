//
//  AppDelegate.swift
//  Rum
//
//  This file is part of Rum.
//
//  Rum is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Rum is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Rum.
//  If not, see https://www.gnu.org/licenses/.
//

import Combine
import Foundation
import SwiftUI
import RumKit

class AppDelegate: NSObject, NSApplicationDelegate {
    @AppStorage("hasShownMoveToApplicationsAlert") private var hasShownMoveToApplicationsAlert = false
    /// Applies saved volumes once bottles load, to programs that were already playing.
    private var bottlesObserver: AnyCancellable?

    func application(_ application: NSApplication, open urls: [URL]) {
        // Test if automatic window tabbing is enabled
        // as it is disabled when ContentView appears
        if NSWindow.allowsAutomaticWindowTabbing, let url = urls.first {
            // Reopen the file after Rum has been opened
            // so that the `onOpenURL` handler is actually called
            NSWorkspace.shared.open(url)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.copyDefaultsFromLegacyIdentifier()
        Self.migrateLegacyDefaults()
    }

    /// Rum's settings live in the defaults domain of its bundle identifier, which changed from
    /// `com.adrianlungu.rum` to `com.lunguini.rum`. Copy the old settings over once, before any
    /// window reads them; keys the new domain already has win. The old domain is left alone so an
    /// older Rum still finds its settings.
    static func copyDefaultsFromLegacyIdentifier() {
        let defaults = UserDefaults.standard
        let markerKey = "copiedLegacyIdentifierDefaults"
        guard !defaults.bool(forKey: markerKey),
              let legacy = Bundle.legacyIdentifier(for: Bundle.rumBundleIdentifier) else { return }
        let current = defaults.persistentDomain(forName: Bundle.rumBundleIdentifier) ?? [:]
        for (key, value) in defaults.persistentDomain(forName: legacy) ?? [:] where current[key] == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: markerKey)
    }

    /// Moves settings saved under pre-rename keys to their new names. Runs before any window
    /// reads them, and only once: the old key is removed afterwards.
    static func migrateLegacyDefaults() {
        let defaults = UserDefaults.standard
        let renamedKeys = ["checkWhiskyWineUpdates": "checkRumWineUpdates"]
        for (oldKey, newKey) in renamedKeys {
            guard let value = defaults.object(forKey: oldKey) else { continue }
            if defaults.object(forKey: newKey) == nil {
                defaults.set(value, forKey: newKey)
            }
            defaults.removeObject(forKey: oldKey)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Older installs kept only the Sikarugir template's Frameworks; Sikarugir's Wine 11 needs the
        // template's DXMT too. Does nothing when there's no Sikarugir engine or it's current.
        Task.detached(priority: .background) {
            await RumWineInstaller.refreshSikarugirTemplateIfNeeded()
        }
        // Per-bottle and per-program volume, applied to running programs. Taps nothing while every
        // volume is full, so macOS asks for the audio recording permission only once one isn't.
        MainActor.assumeIsolated {
            AudioVolumeMixer.shared.start { BottleVM.shared.bottles.volume(for: $0) }
            bottlesObserver = BottleVM.shared.$bottles
                .receive(on: DispatchQueue.main)
                .sink { _ in MainActor.assumeIsolated { AudioVolumeMixer.shared.refresh() } }
        }
        if !hasShownMoveToApplicationsAlert && !AppDelegate.insideAppsFolder {
            DispatchQueue.main.asyncAfter(deadline: .now()) {
                NSApp.activate(ignoringOtherApps: true)
                self.showAlertOnFirstLaunch()
                self.hasShownMoveToApplicationsAlert = true
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if UserDefaults.standard.bool(forKey: "killOnTerminate") {
            // The process exits as soon as this returns, so a plain async `Task` would never run.
            // Block (bounded) until the bottles are actually killed. This delegate method is always
            // called on the main thread, so assuming main-actor isolation here is safe.
            MainActor.assumeIsolated {
                RumApp.killBottlesAndWaitBlocking()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    private static var appUrl: URL? {
        Bundle.main.resourceURL?.deletingLastPathComponent().deletingLastPathComponent()
    }

    private static let expectedUrl = URL(fileURLWithPath: "/Applications/Rum.app")

    private static var insideAppsFolder: Bool {
        if let url = appUrl {
            return url.path.contains("Xcode") || url.path.contains(expectedUrl.path)
        }
        return false
    }

    @MainActor
    private func showAlertOnFirstLaunch() {
        let alert = NSAlert()
        alert.messageText = String(localized: "showAlertOnFirstLaunch.messageText")
        alert.informativeText = String(localized: "showAlertOnFirstLaunch.informativeText")
        alert.addButton(withTitle: String(localized: "showAlertOnFirstLaunch.button.moveToApplications"))
        alert.addButton(withTitle: String(localized: "showAlertOnFirstLaunch.button.dontMove"))

        let response = alert.runModal()

        if response == .alertFirstButtonReturn {
            let appURL = Bundle.main.bundleURL

            do {
                _ = try FileManager.default.replaceItemAt(AppDelegate.expectedUrl, withItemAt: appURL)
                NSWorkspace.shared.open(AppDelegate.expectedUrl)
            } catch {
                print("Failed to move the app: \(error)")
            }
        }
    }
}
