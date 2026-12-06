//
//  RumCmd.swift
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

class RumCmd {
    /// Links `/usr/local/bin/rum` to the bundled CLI. Uses AppleScript because there is no good
    /// API for privileged file operations; the path goes through `quoted form of`.
    @MainActor
    static func install() async {
        guard let rumCmdURL = Bundle.main.url(forResource: "RumCmd", withExtension: nil) else { return }
        let path = rumCmdURL.path(percentEncoded: false).appleScriptLiteral
        let script = """
        do shell script "mkdir -p /usr/local/bin && ln -fs " & quoted form of \(path) & " /usr/local/bin/rum" \
        with administrator privileges
        """
        guard let message = AppleScript.run(script) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "alert.message")
        alert.informativeText = String(localized: "alert.info") + message
        alert.alertStyle = .critical
        alert.addButton(withTitle: String(localized: "button.ok"))
        alert.runModal()
    }
}
