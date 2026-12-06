//
//  Winetricks.swift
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
import AppKit
import RumKit

enum WinetricksCategories: String {
    case apps
    case benchmarks
    case dlls
    case fonts
    case games
    case settings
}

struct WinetricksVerb: Identifiable {
    var id = UUID()

    var name: String
    var description: String
}

struct WinetricksCategory {
    var category: WinetricksCategories
    var verbs: [WinetricksVerb]
}

class Winetricks {
    static let winetricksURL: URL = RumWineInstaller.libraryFolder
        .appending(path: "winetricks")
    static let verbsURL: URL = RumWineInstaller.libraryFolder
        .appending(path: "verbs.txt")

    /// Official self-contained winetricks script.
    private static let winetricksDownloadURL = URL(
        string: "https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks"
    )

    /// Ensures the `winetricks` script and its `verbs.txt` verb list exist in the library folder,
    /// downloading/generating them on first use. Rum's installer does not bundle these, so the
    /// Winetricks UI would otherwise open with an empty list. Returns `true` when the verb list
    /// is available to parse.
    @discardableResult
    static func ensureInstalled() async -> Bool {
        let fileManager = FileManager.default
        let libraryFolder = RumWineInstaller.libraryFolder

        // Older versions cached failures (an HTTP error page as the script, an empty verb list);
        // drop those so they are fetched again.
        if let script = try? FileHandle(forReadingFrom: winetricksURL) {
            let head = try? script.read(upToCount: 2)
            try? script.close()
            if head != Data("#!".utf8) {
                try? fileManager.removeItem(at: winetricksURL)
            }
        }
        if let verbs = try? String(contentsOf: verbsURL, encoding: .utf8), !verbs.contains("=====") {
            try? fileManager.removeItem(at: verbsURL)
        }

        if !fileManager.fileExists(atPath: winetricksURL.path(percentEncoded: false)) {
            guard let winetricksDownloadURL else { return false }
            do {
                if !fileManager.fileExists(atPath: libraryFolder.path(percentEncoded: false)) {
                    try fileManager.createDirectory(at: libraryFolder, withIntermediateDirectories: true)
                }
                let (data, response) = try await URLSession.shared.data(from: winetricksDownloadURL)
                // Don't save an error page as the script: it would count as installed forever.
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200, data.starts(with: Data("#!".utf8)) else {
                    print("Failed to download winetricks: HTTP \(status)")
                    return false
                }
                try data.write(to: winetricksURL, options: .atomic)
                try fileManager.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: winetricksURL.path(percentEncoded: false)
                )
            } catch {
                print("Failed to download winetricks: \(error)")
                return false
            }
        }

        if !fileManager.fileExists(atPath: verbsURL.path(percentEncoded: false)) {
            await generateVerbs()
        }

        return fileManager.fileExists(atPath: verbsURL.path(percentEncoded: false))
    }

    /// Runs `winetricks list-all` headlessly and captures its output into `verbs.txt`. The
    /// output is already grouped as `===== category =====` blocks, which `parseVerbs` expects.
    /// Nothing is written when the command fails or lists no categories, so it is retried next time.
    private static func generateVerbs() async {
        guard let resourcesURL = Bundle.main.url(forResource: "cabextract", withExtension: nil)?
            .deletingLastPathComponent() else { return }
        RumWineInstaller.linkSikarugirSupportLibraries()

        let binPath = RumWineInstaller.binFolder.path
        let resPath = resourcesURL.path(percentEncoded: false)
        let wineName = Wine.wineBinary.lastPathComponent
        let tricks = winetricksURL.path(percentEncoded: false)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [
            "-c",
            "PATH=\("\(binPath):\(resPath)".shellQuoted):$PATH WINE=\(wineName.shellQuoted)"
                + " \(tricks.shellQuoted) list-all"
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let output = String(data: data, encoding: .utf8), output.contains("=====") else {
                print("winetricks list-all failed (status \(process.terminationStatus)); not caching its output")
                return
            }
            try data.write(to: verbsURL, options: .atomic)
        } catch {
            print("Failed to generate winetricks verbs: \(error)")
        }
    }

    static func runCommand(command: String, bottle: Bottle) async {
        guard let resourcesURL = Bundle.main.url(forResource: "cabextract", withExtension: nil)?
            .deletingLastPathComponent() else { return }
        // Winetricks runs under /bin/sh, which SIP strips DYLD_* from, so the engine has to be able
        // to find its @rpath libraries on its own. Cheap and idempotent; also repairs engines that
        // were installed before this linking existed.
        RumWineInstaller.linkSikarugirSupportLibraries()

        let wineBinary = Wine.wineBinary(for: bottle)
        let binPath = wineBinary.deletingLastPathComponent().path
        let resPath = resourcesURL.path(percentEncoded: false)
        let prefix = bottle.url.path
        let tricks = winetricksURL.path(percentEncoded: false)
        var wineEnvironment: [String: String] = [:]
        bottle.settings.environmentVariables(wineEnv: &wineEnvironment)
        wineEnvironment.merge(
            RumWineInstaller.graphicsEnvironment(
                for: bottle.settings.graphicsBackend,
                engineID: bottle.settings.wineEngineID
            ),
            uniquingKeysWith: { _, newValue in newValue }
        )
        // $PATH must stay outside the quotes so the shell expands it; otherwise winetricks
        // loses /usr/bin and /bin and every helper it shells out to is "command not found".
        var winetricksCmd = "PATH=\("\(binPath):\(resPath)".shellQuoted):$PATH"
            + " WINE=\(wineBinary.path.shellQuoted)"
            + " WINEPREFIX=\(prefix.shellQuoted)"
        for (key, value) in wineEnvironment where key != "PATH" {
            winetricksCmd += " \(key)=\(value.shellQuoted)"
        }
        winetricksCmd += " \(tricks.shellQuoted) \(command.shellQuoted)"

        let script = AppleScript.terminalScript(running: winetricksCmd)
        await MainActor.run {
            guard let message = AppleScript.run(script) else { return }
            let alert = NSAlert()
            alert.messageText = String(localized: "alert.message")
            alert.informativeText = String(localized: "alert.info") + " \(command): " + message
            alert.alertStyle = .critical
            alert.addButton(withTitle: String(localized: "button.ok"))
            alert.runModal()
        }
    }

    static func parseVerbs() async -> [WinetricksCategory] {
        // Make sure the winetricks script and verb list are present before reading them.
        guard await ensureInstalled() else { return [] }

        // Grab the verbs file
        let verbs: String = (try? String(contentsOf: verbsURL, encoding: .utf8)) ?? String()

        // Read the file line by line
        let lines = verbs.components(separatedBy: "\n")
        var categories: [WinetricksCategory] = []
        var currentCategory: WinetricksCategory?

        for line in lines {
            // Categories are label as "===== <name> ====="
            if line.starts(with: "=====") {
                // If we have a current category, add it to the list
                if let currentCategory = currentCategory {
                    categories.append(currentCategory)
                }

                // Create a new category
                // Capitalize the first letter of the category name
                let categoryName = line.replacingOccurrences(of: "=====", with: "").trimmingCharacters(in: .whitespaces)
                if let cateogry = WinetricksCategories(rawValue: categoryName) {
                    currentCategory = WinetricksCategory(category: cateogry,
                                                         verbs: [])
                } else {
                    currentCategory = nil
                }
            } else {
                guard currentCategory != nil else {
                    continue
                }

                // If we have a current category, add the verb to it
                // Verbs eg. "3m_library               3M Cloud Library (3M Company, 2015) [downloadable]"
                let verbName = line.components(separatedBy: " ")[0]
                let verbDescription = line.replacingOccurrences(of: "\(verbName) ", with: "")
                    .trimmingCharacters(in: .whitespaces)
                currentCategory?.verbs.append(WinetricksVerb(name: verbName, description: verbDescription))
            }
        }

        // Add the last category
        if let currentCategory = currentCategory {
            categories.append(currentCategory)
        }

        return categories
    }
}
