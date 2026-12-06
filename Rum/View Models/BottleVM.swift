//
//  BottleVM.swift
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

import Foundation
import SemanticVersion
import RumKit

// swiftlint:disable:next todo
// TODO: Don't use unchecked!
final class BottleVM: ObservableObject, @unchecked Sendable {
    @MainActor static let shared = BottleVM()

    var bottlesList = BottleData()
    @Published var bottles: [Bottle] = []

    @MainActor
    func loadBottles() {
        bottles = bottlesList.loadBottles()
    }

    /// UserDefaults key of the bottle the Library's Run button uses.
    static let defaultBottleKey = "libraryDefaultBottleURL"

    /// Bottles that can run programs right now, sorted by name.
    var availableBottles: [Bottle] {
        bottles.filter { $0.isAvailable && !$0.inFlight }.sorted()
    }

    /// The bottle new programs run in: the user's choice if it is still available, otherwise the
    /// first 64-bit bottle, otherwise any bottle.
    func defaultBottle(preferredURL: URL?) -> Bottle? {
        let bottles = availableBottles
        return bottles.first { $0.url == preferredURL }
            ?? bottles.first { $0.settings.architecture == .win64 }
            ?? bottles.first
    }

    func countActive() -> Int {
        return bottles.filter { $0.isAvailable == true }.count
    }

    func createNewBottle(
        bottleName: String,
        winVersion: WinVersion,
        architecture: BottleArchitecture,
        bottleURL: URL
    ) -> URL {
        let newBottleDir = bottleURL.appending(path: UUID().uuidString)
        Task.detached {
            do {
                try await self.createBottle(
                    at: newBottleDir, name: bottleName, winVersion: winVersion, architecture: architecture
                )
            } catch {
                print("Failed to create new bottle: \(error)")
            }
        }
        return newBottleDir
    }

    /// Creates the "Default" 64-bit bottle the Library runs programs in, and makes it the default.
    /// Used by setup so beginners never have to create a bottle themselves.
    func createDefaultBottle() async throws -> URL {
        let location = UserDefaults.standard.url(forKey: "defaultBottleLocation") ?? BottleData.defaultBottleDir
        let url = location.appending(path: UUID().uuidString)
        let name = String(localized: "Default",
                              comment: "The default bottle’s name, or the global Wine engine")
        try await createBottle(at: url, name: name, winVersion: .win10, architecture: .win64)
        UserDefaults.standard.set(url, forKey: Self.defaultBottleKey)
        return url
    }

    /// The best renderer the engine can use: DXMT, then DXVK, then WineD3D (always available).
    static func preferredGraphicsBackend(
        for architecture: BottleArchitecture,
        engineID: String?
    ) -> GraphicsBackend {
        let available = RumWineInstaller.graphicsBackendAvailability(for: architecture, engineID: engineID)
            .filter(\.isAvailable).map(\.backend)
        return [GraphicsBackend.dxmt, .dxvk].first(where: available.contains) ?? .wineD3D
    }

    /// Creates and boots a prefix at `newBottleDir`. Returns once Wine has finished setting it up.
    func createBottle(
        at newBottleDir: URL,
        name bottleName: String,
        winVersion: WinVersion,
        architecture: BottleArchitecture
    ) async throws {
        var bottleId: Bottle?
        do {
            try FileManager.default.createDirectory(
                atPath: newBottleDir.path(percentEncoded: false),
                withIntermediateDirectories: true
            )
            let bottle = Bottle(bottleUrl: newBottleDir, inFlight: true)
            bottleId = bottle

            await MainActor.run {
                self.bottles.append(bottle)
                // Pin new bottles to the engine that created their prefix. Existing bottles
                // with a nil ID continue to follow the global default for compatibility.
                let engineID = (try? RumWineInstaller.wineEngine(for: nil))?.id
                bottle.settings.wineEngineID = engineID
                bottle.settings.graphicsBackend = Self.preferredGraphicsBackend(
                    for: architecture, engineID: engineID
                )
                bottle.settings.windowsVersion = winVersion
                bottle.settings.architecture = architecture
                bottle.settings.name = bottleName
            }

            try await Wine.changeWinVersion(bottle: bottle, win: winVersion)
            // wineboot failing leaves a prefix that looks fine but can't run anything.
            guard RumWineInstaller.isPrefixInitialized(newBottleDir) else {
                let message = if let engine = (try? RumWineInstaller.wineEngine(for: nil))?.displayName {
                    String(localized: """
                        \(engine) couldn't set up the bottle. Choose another engine in Wine Manager and try again.
                        """)
                } else {
                    String(localized: """
                        The Wine engine couldn't set up the bottle. Choose another engine in Wine Manager and try again.
                        """)
                }
                throw BottleCreationError(errorDescription: message)
            }
            let wineVer = try await Wine.wineVersion(bottle: bottle)

            await MainActor.run {
                bottle.settings.wineVersion = SemanticVersion(wineVer)
                    ?? SemanticVersion(0, 0, 0)
                self.bottlesList.paths.append(newBottleDir)
                self.loadBottles()
            }
        } catch {
            if let bottle = bottleId {
                await MainActor.run {
                    if let index = self.bottles.firstIndex(of: bottle) {
                        self.bottles.remove(at: index)
                    }
                }
            }
            // Best-effort cleanup of the directory created above so a failed creation
            // doesn't leave an orphaned prefix on disk.
            try? FileManager.default.removeItem(at: newBottleDir)
            throw error
        }
    }
}

struct BottleCreationError: LocalizedError {
    let errorDescription: String?
}
