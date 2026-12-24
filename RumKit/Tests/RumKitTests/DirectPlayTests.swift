//
//  DirectPlayTests.swift
//  RumKitTests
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

final class DirectPlayTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "DirectPlayTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Detection

    func testGameThatCreatesDirectPlayThroughCOMIsRecognised() throws {
        let game = try makeProgram("game.exe", containing: DirectPlayDetector.markers[0])
        XCTAssertTrue(DirectPlayDetector.usesDirectPlay(programAt: game))
    }

    func testMarkersAreTheClassIDsAsStoredInABinary() throws {
        for (marker, text) in zip(DirectPlayDetector.markers, [
            "D1EB6D20-8923-11D0-9D97-00A0C90A43CB", "2FE8F810-B2A5-11D0-A787-0000F803ABFC"
        ]) {
            let big = withUnsafeBytes(of: try XCTUnwrap(UUID(uuidString: text)).uuid) { Array($0) }
            let stored = [3, 2, 1, 0, 5, 4, 7, 6].map { big[$0] } + big[8...]
            XCTAssertEqual(marker, Data(stored), text)
        }
    }

    func testLauncherNextToTheGameIsRecognised() throws {
        let launcher = try makeProgram("launcher.exe")
        XCTAssertFalse(DirectPlayDetector.usesDirectPlay(programAt: launcher))
        _ = try makeProgram("Network.DLL", containing: DirectPlayDetector.markers[1])
        XCTAssertTrue(DirectPlayDetector.usesDirectPlay(programAt: launcher))
    }

    func testOtherProgramsAreLeftAlone() throws {
        XCTAssertFalse(DirectPlayDetector.usesDirectPlay(programAt: try makeProgram("plain.exe")))
        XCTAssertFalse(DirectPlayDetector.usesDirectPlay(programAt: root.appending(path: "missing.exe")))
        let modern = try makeProgram("modern.exe", magic: 0x20B, containing: DirectPlayDetector.markers[0])
        XCTAssertFalse(DirectPlayDetector.usesDirectPlay(programAt: modern), "DirectPlay is 32-bit only")
    }

    func testGameWithItsOwnDirectPlayIsLeftAlone() throws {
        let game = try makeProgram("game.exe", containing: DirectPlayDetector.markers[0])
        _ = try makeProgram("DPlayX.dll", containing: DirectPlayDetector.markers[0])
        XCTAssertFalse(DirectPlayDetector.usesDirectPlay(programAt: game))
    }

    // MARK: - Bottle files

    func testOnlyWinesOwnFilesAreReplaced() throws {
        let source = try makeRuntime()
        let bottle = Bottle(bottleUrl: root.appending(path: "bottle"))
        bottle.settings.architecture = .win64
        let syswow64 = bottle.url.appending(path: "drive_c/windows/syswow64")
        let system32 = bottle.url.appending(path: "drive_c/windows/system32")
        for folder in [syswow64, system32] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try wineBuiltin().write(to: folder.appending(path: "dplayx.dll"))
        }
        try Data("by hand".utf8).write(to: syswow64.appending(path: "dpwsockx.dll"))

        try Wine.installDirectPlay(from: source, into: bottle)
        try Wine.installDirectPlay(from: source, into: bottle)

        XCTAssertEqual(try Data(contentsOf: syswow64.appending(path: "dplayx.dll")), Data("ms-dplayx.dll".utf8))
        XCTAssertEqual(try Data(contentsOf: syswow64.appending(path: "dplaysvr.exe")), Data("ms-dplaysvr.exe".utf8))
        XCTAssertEqual(try Data(contentsOf: syswow64.appending(path: "dpwsockx.dll")), Data("by hand".utf8))
        XCTAssertEqual(try Data(contentsOf: system32.appending(path: "dplayx.dll")), wineBuiltin())
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: syswow64.path).filter { $0.contains("tmp") }
        XCTAssertEqual(leftovers, [])
    }

    func testDamagedFileIsNotInstalled() throws {
        let source = try makeRuntime()
        let library = root.appending(path: "Libraries")
        XCTAssertThrowsError(try RumWineInstaller.installDirectPlay(
            fromFolder: source, checksums: DirectPlayRuntime.files, in: library
        ))
        XCTAssertFalse(RumWineInstaller.isDirectPlayInstalled(in: library))

        let checksums = try DirectPlayRuntime.files.keys.reduce(into: [String: String]()) {
            $0[$1] = try RumWineInstaller.sha256OfFile(at: source.appending(path: $1))
        }
        try RumWineInstaller.installDirectPlay(fromFolder: source, checksums: checksums, in: library)
        XCTAssertTrue(RumWineInstaller.isDirectPlayInstalled(in: library))
    }

    // MARK: - Launch

    func testOverridesAreAddedAndExplicitOnesKept() throws {
        var environment = ["WINEDLLOVERRIDES": "d3d11=n,b;dplayx=b"]
        Wine.applyDirectPlayEnvironment(to: &environment)
        let overrides = try XCTUnwrap(environment["WINEDLLOVERRIDES"]).split(separator: ";").map(String.init)
        XCTAssertEqual(Array(overrides.prefix(2)), ["d3d11=n,b", "dplayx=b"])
        XCTAssertEqual(Set(overrides.dropFirst(2)), [
            "dplaysvr.exe=n,b", "dpmodemx=n,b", "dpnhpast=n,b", "dpnhupnp=n,b", "dpwsockx=n,b"
        ])
    }

    func testDownloadProgressIsShownOnlyWhileStarting() {
        let bottle = Bottle(bottleUrl: root)
        let game = root.appending(path: "game.exe")
        bottle.programDownloadDidProgress(game, received: 1, expected: 2)
        XCTAssertNil(bottle.launchDownloads[game])
        bottle.programDidStart(game)
        bottle.programDownloadDidProgress(game, received: 1, expected: -1)
        XCTAssertNil(bottle.launchDownloads[game])
        bottle.programDownloadDidProgress(game, received: 1, expected: 2)
        XCTAssertEqual(bottle.launchDownloads[game], 50)
        bottle.programDidLaunch(game)
        XCTAssertNil(bottle.launchDownloads[game])
    }

    func testHelperIsStoppedOnlyWhenNothingElseRuns() {
        func idle(_ names: String...) -> Bool {
            Wine.isDirectPlayIdle(names.map { WineProcess(name: $0, pid: "1") })
        }
        XCTAssertTrue(idle("services.exe", "explorer.exe", "DPLAYSVR.EXE", "tasklist.exe"))
        XCTAssertFalse(idle("services.exe", "dplaysvr.exe", "MFatigue.exe"), "its launcher may have closed")
        XCTAssertFalse(idle("services.exe", "explorer.exe"), "nothing to stop")
    }

    func testLogSaysWhichDirectPlayTheBottleHas() throws {
        let bottle = Bottle(bottleUrl: root.appending(path: "bottle"))
        let syswow64 = bottle.url.appending(path: "drive_c/windows/syswow64")
        try FileManager.default.createDirectory(at: syswow64, withIntermediateDirectories: true)
        for name in ["dplayx.dll", "dpwsockx.dll"] { try wineBuiltin().write(to: syswow64.appending(path: name)) }

        XCTAssertEqual(Wine.directPlayInfo(.notNeeded, bottle: bottle), "")
        let offline = DirectPlaySupport(isNeeded: true, problem: "offline")
        XCTAssertTrue(Wine.directPlayInfo(offline, bottle: bottle).hasPrefix("DirectPlay: Wine"))
        XCTAssertTrue(Wine.directPlayInfo(offline, bottle: bottle).contains("offline"))
        try Wine.installDirectPlay(from: try makeRuntime(), into: bottle)
        XCTAssertEqual(Wine.directPlayInfo(offline, bottle: bottle), "DirectPlay: Microsoft\n\n")
    }

    // MARK: - Fixtures

    /// The smallest file `PEFile` reads: a DOS header, the PE signature and an optional header's magic.
    private func makeProgram(_ name: String, magic: UInt16 = 0x10B, containing marker: Data = Data()) throws -> URL {
        var data = Data(count: 0x400)
        func put(_ value: UInt16, at offset: Int) {
            data[offset] = UInt8(value & 0xFF)
            data[offset + 1] = UInt8(value >> 8)
        }
        put(0x5A4D, at: 0)
        put(0x80, at: 0x3C)
        put(0x4550, at: 0x80)
        put(0xE0, at: 0x80 + 20)
        put(magic, at: 0x80 + 24)
        let url = root.appending(path: name)
        try (data + marker + Data(count: 16)).write(to: url)
        return url
    }

    private func makeRuntime() throws -> URL {
        let folder = root.appending(path: "runtime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in DirectPlayRuntime.files.keys {
            try Data("ms-\(name)".utf8).write(to: folder.appending(path: name))
        }
        return folder
    }

    private func wineBuiltin() -> Data {
        Data(count: 0x40) + Data("Wine builtin DLL\0".utf8) + Data(count: 32)
    }
}
