//
//  WinetricksCommandTests.swift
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

final class WinetricksCommandTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        // Quotes and spaces, as in "Application Support" and people's bottle names.
        root = FileManager.default.temporaryDirectory.appending(path: "Wine tricks' \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testLibraryPathsAndWineReachWinetricks() throws {
        let result = try run(script: """
            #!/bin/sh
            printf '%s|' "$1" "$0" "$WINE" "$WINE64" "$WINEPREFIX" "$DYLD_FALLBACK_LIBRARY_PATH"
            command -v ls >/dev/null && printf 'path ok'
            exit 0
            """)
        XCTAssertEqual(result.status, 0)
        let wine = root.appending(path: "bin/wine").path
        let script = root.appending(path: "winetricks").path
        XCTAssertTrue(
            result.output.hasPrefix("directplay|\(script)|\(wine)|\(wine)|\(root.path)/prefix|/a b/lib|path ok"),
            result.output
        )
        XCTAssertTrue(result.output.contains("Installed directplay."), result.output)
    }

    func testFailureIsReported() throws {
        let result = try run(script: "#!/bin/sh\nexit 3\n")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("directplay was not installed."), result.output)
        XCTAssertFalse(result.output.contains("Installed directplay."), result.output)
    }

    func testOlderEnginesKeepTheirOwnWine64() throws {
        let bin = root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data().write(to: bin.appending(path: "wine64"))
        let result = try run(script: "#!/bin/sh\nprintf '%s' \"$WINE64\"\n")
        XCTAssertTrue(result.output.hasPrefix(bin.appending(path: "wine64").path), result.output)
    }

    private func run(script: String) throws -> (status: Int32, output: String) {
        let url = root.appending(path: "winetricks")
        try Data(script.utf8).write(to: url)
        let command = Wine.winetricksCommand(
            verb: "directplay", script: url, toolsFolder: root, prefix: root.appending(path: "prefix"),
            engine: Wine.WinetricksEngine(wine: root.appending(path: "bin/wine"), environment: [
                "DYLD_FALLBACK_LIBRARY_PATH": "/a b/lib", "PATH": "/nowhere", "not a name": "x"
            ])
        )
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", command]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(bytes: data, encoding: .utf8) ?? "")
    }
}

final class WineProcessTests: XCTestCase {
    func testWine11TableIsRead() {
        let output = """
            \r
            Image Name                     PID Session Name        Session#    Mem Usage\r
            ========================= ======== ================ =========== ============\r
            services.exe                    56 Console                    1          0 K\r
            Metal Fatigue.exe              276 Console                    1     12,345 K\r
            """
        XCTAssertEqual(WineProcess.parse(tasklist: output), [
            WineProcess(name: "services.exe", pid: "56"), WineProcess(name: "Metal Fatigue.exe", pid: "276")
        ])
    }

    func testOlderFormatIsRead() {
        XCTAssertEqual(
            WineProcess.parse(tasklist: "0024:fixme:x:y stub\nexplorer.exe,68\r\n"),
            [WineProcess(name: "explorer.exe", pid: "68")]
        )
    }
}
