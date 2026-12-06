//
//  ShellEscapingTests.swift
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

import XCTest
@testable import RumKit

final class ShellEscapingTests: XCTestCase {
    private let hostile = [
        "plain", "with space", "it's", "\"; rm -rf ~; \"", "$(touch /tmp/pwned)", "`id`", "back\\slash",
        "semi;colon", "$HOME", "new\nline", "", "KEY=\"value\" other='x'"
    ]

    func testShellQuotedIsOneLiteralWord() throws {
        for value in hostile {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "printf %s \(value.shellQuoted)"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(String(data: output, encoding: .utf8), value)
        }
    }

    @MainActor
    func testAppleScriptLiteralRoundTrips() throws {
        for value in hostile {
            let script = try XCTUnwrap(NSAppleScript(source: "return \(value.appleScriptLiteral)"))
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            XCTAssertNil(error, value)
            // AppleScript returns line endings as typed; compare ignoring \r vs \n.
            XCTAssertEqual(result.stringValue?.replacingOccurrences(of: "\r", with: "\n"), value)
        }
    }

    func testTerminalScriptEmbedsTheCommandAsALiteral() {
        let command = "WINEPREFIX='/a b' \"x\" \\"
        let script = AppleScript.terminalScript(running: command)
        XCTAssertTrue(script.contains("do script \(command.appleScriptLiteral)"))
    }

    func testShellVariableNames() {
        XCTAssertTrue(Wine.isShellVariableName("WINEPREFIX"))
        XCTAssertTrue(Wine.isShellVariableName("_A1"))
        XCTAssertFalse(Wine.isShellVariableName("1A"))
        XCTAssertFalse(Wine.isShellVariableName("A B"))
        XCTAssertFalse(Wine.isShellVariableName("A;rm"))
        XCTAssertFalse(Wine.isShellVariableName(""))
    }
}
