//
//  Wine+Winetricks.swift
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

extension Wine {
    /// What Winetricks needs from a bottle's engine.
    public struct WinetricksEngine {
        let wine: URL
        let environment: [String: String]

        public init(wine: URL, environment: [String: String]) {
            self.wine = wine
            self.environment = environment
        }
    }

    /// A shell command that installs `verb` with Winetricks and then says whether it worked. It
    /// runs in the user's own shell in Terminal, which may not be a POSIX one, so everything
    /// happens inside a single `sh -c`.
    ///
    /// Winetricks is sourced rather than started. It is a `/bin/sh` script, and macOS removes
    /// `DYLD_*` variables when a system shell starts, so engines that need them to find their
    /// libraries (Sikarugir's Wine 11) could not run. Set inside the shell, they reach Wine.
    ///
    /// `WINE64` is set because Winetricks otherwise asks `lipo` which Wine to use. `lipo` comes with
    /// Apple's developer tools; without them Winetricks finds no Wine and gives up.
    public static func winetricksCommand(
        verb: String, script: URL, toolsFolder: URL, prefix: URL, engine: WinetricksEngine
    ) -> String {
        let folder = engine.wine.deletingLastPathComponent()
        let wine64 = folder.appending(path: "wine64")
        let hasWine64 = FileManager.default.fileExists(atPath: wine64.path)

        var variables = engine.environment.filter { isShellVariableName($0.key) && $0.key != "PATH" }
        variables["WINE"] = engine.wine.path
        variables["WINE64"] = (hasWine64 ? wine64 : engine.wine).path
        variables["WINEPREFIX"] = prefix.path(percentEncoded: false)

        let installed = String(localized: "Installed \(verb).", bundle: .rumKit,
            comment: "Shown in Terminal; the value is a Winetricks component, e.g. directplay")
        let failed = String(localized: "\(verb) was not installed. The reason is above.", bundle: .rumKit,
            comment: "Shown in Terminal; the value is a Winetricks component, e.g. directplay")

        // $PATH stays outside the quotes so the shell expands it; Winetricks needs /usr/bin and /bin.
        let lines = ["export PATH=\("\(folder.path):\(toolsFolder.path)".shellQuoted):\"$PATH\""]
            + variables.sorted { $0.key < $1.key }.map { "export \($0.key)=\($0.value.shellQuoted)" }
            // In a subshell, as Winetricks ends with `exit`.
            + ["if ( . \"$0\" ); then printf '\\n%s\\n' \(installed.shellQuoted)",
               "else printf '\\n%s\\n' \(failed.shellQuoted); exit 1; fi"]
        return ["/bin/sh", "-c", lines.joined(separator: "\n").shellQuoted,
                script.path(percentEncoded: false).shellQuoted, verb.shellQuoted].joined(separator: " ")
    }
}
