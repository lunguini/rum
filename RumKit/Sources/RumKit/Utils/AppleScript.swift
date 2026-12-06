//
//  AppleScript.swift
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
import os.log

/// Builds and runs AppleScript. Interpolate values with `String.appleScriptLiteral` (and shell
/// words with `String.shellQuoted`) so names and paths can't break out of the script.
public enum AppleScript {
    /// A script that opens a new Terminal window running the shell `command`.
    public static func terminalScript(running command: String) -> String {
        """
        tell application "Terminal"
            activate
            do script \(command.appleScriptLiteral)
        end tell
        """
    }

    /// Compiles and runs `source`. `NSAppleScript` isn't thread-safe, so this runs on the main
    /// actor. Returns the error message on failure, `nil` on success.
    @MainActor @discardableResult
    public static func run(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else {
            return String(localized: "Could not create the AppleScript.", bundle: .rumKit,
                comment: "Error when opening a program in Terminal")
        }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        guard let error else { return nil }
        Logger.wineKit.error("AppleScript failed: \(error)")
        return (error[NSAppleScript.errorMessage] as? String) ?? "\(error)"
    }
}
