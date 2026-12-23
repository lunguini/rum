//
//  Bundle+Extensions.swift
//  RumKit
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

public extension Bundle {
    /// Rum's bundle identifier since it moved to the lunguini organisation.
    static let currentRumIdentifier = "com.lunguini.rum"
    /// The identifier Rum used before, which existing installs keep their data under.
    static let legacyRumIdentifier = "com.adrianlungu.rum"

    /// The running bundle's identifier. The `rum` CLI has no bundle of its own and uses Rum's.
    static var rumBundleIdentifier: String {
        return Bundle.main.bundleIdentifier ?? currentRumIdentifier
    }

    /// Rum's full version, pre-release label included (`2.0.0-beta.3`). Release builds keep
    /// `CFBundleShortVersionString` numeric, so the tag's version is stored as `RumFullVersion`.
    static var rumVersion: String {
        rumVersion(from: Bundle.main.infoDictionary)
    }

    static func rumVersion(from info: [String: Any]?) -> String {
        if let full = info?["RumFullVersion"] as? String, !full.isEmpty, !full.hasPrefix("$(") {
            return full
        }
        return info?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// The folder Rum's data lives in under `~/Library/Application Support`, `Containers` and
    /// `Logs`. Installs from before the identifier change keep using their existing folders, so
    /// bottles, engines and the library stay where they are; new installs use the new identifier.
    /// Decided once per process, so it can't change while Rum runs.
    static let rumDataFolderName: String = dataFolderName(
        for: dataIdentifier(
            for: rumBundleIdentifier, override: ProcessInfo.processInfo.environment["RUM_CANARY_IDENTIFIER"]
        ),
        library: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    )

    /// Live checks run by the test runner need the engines Rum installed, and name Rum's identifier
    /// in RUM_CANARY_IDENTIFIER. Rum itself ignores it.
    static func dataIdentifier(for identifier: String, override: String?) -> String {
        guard let override, legacyIdentifier(for: identifier) == nil else { return identifier }
        return override
    }

    /// Only Rum's own identifiers (including `.profile.<name>` builds) map to the legacy folders;
    /// anything else, such as the test runner, keeps its own identifier.
    static func dataFolderName(for identifier: String, library: URL) -> String {
        guard let legacy = legacyIdentifier(for: identifier) else { return identifier }
        let legacyDataExists = ["Application Support", "Containers"].contains {
            FileManager.default.fileExists(atPath: library.appending(path: $0).appending(path: legacy).path)
        }
        return legacyDataExists ? legacy : identifier
    }

    /// `com.lunguini.rum[.suffix]` → `com.adrianlungu.rum[.suffix]`; nil for other identifiers.
    static func legacyIdentifier(for identifier: String) -> String? {
        guard identifier == currentRumIdentifier || identifier.hasPrefix(currentRumIdentifier + ".") else {
            return nil
        }
        return legacyRumIdentifier + identifier.dropFirst(currentRumIdentifier.count)
    }
}

public extension Bundle {
    /// RumKit's resource bundle, which holds its translations. SwiftPM's generated `Bundle.module`
    /// stops the program when it can't find the bundle, which could happen to the `rum` CLI run
    /// through its `/usr/local/bin` symlink. This looks in the same places plus next to the real
    /// executable, and otherwise uses the main bundle, where lookups return the English text.
    static let rumKit: Bundle = {
        let name = "RumKit_RumKit.bundle"
        let executable = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath()
        let marker = Bundle(for: RumKitBundleMarker.self)
        let directories: [URL?] = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL,
            marker.resourceURL,
            marker.bundleURL.deletingLastPathComponent(),
            executable.deletingLastPathComponent()
        ]
        for case let directory? in directories {
            if let bundle = Bundle(url: directory.appending(path: name)) { return bundle }
        }
        return .main
    }()
}

private final class RumKitBundleMarker {}
