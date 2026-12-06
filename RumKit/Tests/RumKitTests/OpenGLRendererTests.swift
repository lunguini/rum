//
//  OpenGLRendererTests.swift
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

import CryptoKit
import XCTest
@testable import RumKit

final class OpenGLRendererTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "OpenGLRendererTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - DLL overrides

    func testOverrideIsAppendedToDirect3DOverrides() {
        XCTAssertEqual(
            Wine.dllOverrides("dxgi,d3d11,d3d10core=n,b", adding: "opengl32", order: "n,b"),
            "dxgi,d3d11,d3d10core=n,b;opengl32=n,b"
        )
        XCTAssertEqual(Wine.dllOverrides(nil, adding: "opengl32", order: "n,b"), "opengl32=n,b")
        XCTAssertEqual(Wine.dllOverrides("", adding: "opengl32", order: "n,b"), "opengl32=n,b")
    }

    func testExplicitOpenGLOverrideIsKept() {
        XCTAssertEqual(
            Wine.dllOverrides("dxgi=n;OpenGL32,ddraw=b", adding: "opengl32", order: "n,b"),
            "dxgi=n;OpenGL32,ddraw=b"
        )
    }

    // MARK: - Engine compatibility

    func testWineMajorVersionIsReadFromBuildString() {
        XCTAssertEqual(RumWineInstaller.wineMajorVersion(inBuild: Data("\0wine-11.21 (Staging)\0".utf8)), 11)
        XCTAssertEqual(RumWineInstaller.wineMajorVersion(inBuild: Data("x wine-10.0 (Sikarugir)".utf8)), 10)
        XCTAssertEqual(
            RumWineInstaller.wineMajorVersion(inBuild: Data("wine-staging wine-11.0-8726-g2e2f5fca349".utf8)),
            11
        )
        XCTAssertNil(RumWineInstaller.wineMajorVersion(inBuild: Data("winemetalgl wine-".utf8)))
    }

    func testWineMetalGLNeedsWine11() throws {
        let wine11 = try makeEngine(named: "eleven", build: "wine-11.21 (Staging)")
        let wine10 = try makeEngine(named: "ten", build: "wine-10.0 (Sikarugir)")
        let noUnixSide = try makeEngine(named: "none", build: nil)

        XCTAssertTrue(RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: wine11).isAvailable)
        let old = RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: wine10)
        XCTAssertFalse(old.isAvailable)
        XCTAssertTrue(old.reason?.contains("Wine 11") == true)
        XCTAssertFalse(RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: noUnixSide).isAvailable)
        XCTAssertFalse(RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: nil).isAvailable)
        XCTAssertTrue(RumWineInstaller.openGLRendererAvailability(.apple, engine: wine10).isAvailable)
    }

    // MARK: - Launch environment

    func testEnvironmentAddsModuleAndOverrideOnlyWhenUsable() throws {
        let library = root.appending(path: "Libraries")
        let moduleRoot = try makeModule(in: library.appending(path: "WineMetalGL"), version: "a")
        let wine11 = try makeEngine(named: "eleven", build: "wine-11.21")
        let wine10 = try makeEngine(named: "ten", build: "wine-10.0")
        var settings = BottleSettings()
        settings.openGLRenderer = .wineMetalGL

        var environment = ["WINEDLLPATH": "/engine/lib/wine", "WINEDLLOVERRIDES": "dxgi=n,b"]
        Wine.applyOpenGLEnvironment(to: &environment, settings: settings, engine: wine11, libraryFolder: library)
        XCTAssertEqual(environment["WINEDLLPATH"], "\(moduleRoot.path):/engine/lib/wine")
        XCTAssertEqual(environment["WINEDLLOVERRIDES"], "dxgi=n,b;opengl32=n,b")

        // Applying twice changes nothing.
        let once = environment
        Wine.applyOpenGLEnvironment(to: &environment, settings: settings, engine: wine11, libraryFolder: library)
        XCTAssertEqual(environment, once)

        var oldEngine = ["WINEDLLOVERRIDES": "dxgi=n,b"]
        Wine.applyOpenGLEnvironment(to: &oldEngine, settings: settings, engine: wine10, libraryFolder: library)
        XCTAssertEqual(oldEngine, ["WINEDLLOVERRIDES": "dxgi=n,b"])

        settings.openGLRenderer = .apple
        var apple: [String: String] = [:]
        Wine.applyOpenGLEnvironment(to: &apple, settings: settings, engine: wine11, libraryFolder: library)
        XCTAssertEqual(apple, [:])
    }

    func testOlderBottlesDefaultToAppleOpenGL() throws {
        let plist = try PropertyListEncoder().encode(BottleSettings())
        XCTAssertEqual(try PropertyListDecoder().decode(BottleSettings.self, from: plist).openGLRenderer, .apple)
    }

    // MARK: - Bottle files

    func testInstallBacksUpWineOpenGLAndRemoveRestoresIt() throws {
        let fixture = try makeBottle()
        let (bottle, system32, syswow64) = (fixture.bottle, fixture.system32, fixture.syswow64)
        let engine = try makeEngine(named: "eleven", build: "wine-11.21")
        let moduleRoot = try makeModule(in: root.appending(path: "runtime"), version: "a")
        try write(system32.appending(path: "opengl32.dll"), "wine-opengl32-x64")
        try write(syswow64.appending(path: "opengl32.dll"), "wine-opengl32-x86")

        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "a-x86_64-windows-opengl32.dll")
        try assertFile(system32.appending(path: "winemetalgl.dll"), "a-x86_64-windows-winemetalgl.dll")
        try assertFile(syswow64.appending(path: "opengl32.dll"), "a-i386-windows-opengl32.dll")
        try assertFile(syswow64.appending(path: "winemetalgl.dll"), "a-i386-windows-winemetalgl.dll")

        try OpenGLRuntimeStore.remove(bottle: bottle, engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "wine-opengl32-x64")
        try assertFile(syswow64.appending(path: "opengl32.dll"), "wine-opengl32-x86")
        XCTAssertFalse(FileManager.default.fileExists(atPath: system32.appending(path: "winemetalgl.dll").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: OpenGLRuntimeStore.stateURL(for: bottle).path))
        let backup = system32.appending(path: "opengl32.dll").appendingPathExtension(OpenGLRuntimeStore.backupExtension)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
    }

    func testNewVersionReplacesOldOneAndKeepsOriginalBackup() throws {
        let fixture = try makeBottle()
        let (bottle, system32) = (fixture.bottle, fixture.system32)
        let engine = try makeEngine(named: "eleven", build: "wine-11.21")
        try write(system32.appending(path: "opengl32.dll"), "wine-opengl32-x64")
        let first = try makeModule(in: root.appending(path: "first"), version: "a")
        let second = try makeModule(in: root.appending(path: "second"), version: "b")

        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: first, version: "a", engine: engine)
        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: second, version: "b", engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "b-x86_64-windows-opengl32.dll")

        try OpenGLRuntimeStore.remove(bottle: bottle, engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "wine-opengl32-x64")
    }

    func testWinebootRefreshIsReplacedButHandEditIsNot() throws {
        let fixture = try makeBottle()
        let (bottle, system32) = (fixture.bottle, fixture.system32)
        let engine = try makeEngine(named: "eleven", build: "wine-11.21")
        let moduleRoot = try makeModule(in: root.appending(path: "runtime"), version: "a")
        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)

        // wineboot puts the engine's builtin back: Rum may replace it again.
        try write(system32.appending(path: "opengl32.dll"), "engine-x86_64-windows-opengl32.dll")
        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "a-x86_64-windows-opengl32.dll")

        // Someone else's DLL is not overwritten, and not removed.
        try write(system32.appending(path: "opengl32.dll"), "hand-made")
        XCTAssertThrowsError(
            try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)
        )
        try OpenGLRuntimeStore.remove(bottle: bottle, engine: engine)
        try assertFile(system32.appending(path: "opengl32.dll"), "hand-made")
    }

    func testHandEditedFileKeepsItsBackupOnRemove() throws {
        let fixture = try makeBottle()
        let (bottle, system32) = (fixture.bottle, fixture.system32)
        let engine = try makeEngine(named: "eleven", build: "wine-11.21")
        let moduleRoot = try makeModule(in: root.appending(path: "runtime"), version: "a")
        try write(system32.appending(path: "opengl32.dll"), "wine-opengl32-x64")

        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)
        try write(system32.appending(path: "opengl32.dll"), "hand-made")
        try OpenGLRuntimeStore.remove(bottle: bottle, engine: engine)

        try assertFile(system32.appending(path: "opengl32.dll"), "hand-made")
        let backup = system32.appending(path: "opengl32.dll").appendingPathExtension(OpenGLRuntimeStore.backupExtension)
        try assertFile(backup, "wine-opengl32-x64")
    }

    func testRemoveWithoutBackupRestoresEngineBuiltin() throws {
        let fixture = try makeBottle()
        let (bottle, system32) = (fixture.bottle, fixture.system32)
        let engine = try makeEngine(named: "eleven", build: "wine-11.21")
        let moduleRoot = try makeModule(in: root.appending(path: "runtime"), version: "a")

        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: engine)
        try OpenGLRuntimeStore.remove(bottle: bottle, engine: engine)
        // Without its own opengl32.dll a prefix can't run OpenGL programs at all.
        try assertFile(system32.appending(path: "opengl32.dll"), "engine-x86_64-windows-opengl32.dll")
    }

    func testThirtyTwoBitBottleGetsThirtyTwoBitBuildInSystem32() throws {
        let fixture = try makeBottle()
        let (bottle, system32, syswow64) = (fixture.bottle, fixture.system32, fixture.syswow64)
        try FileManager.default.removeItem(at: syswow64)
        bottle.settings.architecture = .win32
        let moduleRoot = try makeModule(in: root.appending(path: "runtime"), version: "a")

        try OpenGLRuntimeStore.install(bottle: bottle, moduleRoot: moduleRoot, version: "a", engine: nil)
        try assertFile(system32.appending(path: "opengl32.dll"), "a-i386-windows-opengl32.dll")
    }

    // MARK: - Runtime install

    func testInstallRejectsArchiveWithWrongChecksum() throws {
        let tarball = try makeReleaseArchive()
        let release = WineMetalGLRelease(
            version: "9.9.9", assetName: "x.tar.gz", sha256: String(repeating: "0", count: 64), size: 1
        )
        let library = root.appending(path: "Libraries")
        XCTAssertThrowsError(try RumWineInstaller.installWineMetalGL(from: tarball, release: release, in: library)) {
            guard case WineMetalGLError.checksumMismatch = $0 else {
                return XCTFail("Unexpected error \($0)")
            }
        }
        XCTAssertFalse(RumWineInstaller.isWineMetalGLInstalled(in: library))
    }

    func testInstallUnpacksVerifiedArchive() throws {
        let tarball = try makeReleaseArchive()
        let hash = SHA256.hash(data: try Data(contentsOf: tarball)).map { String(format: "%02x", $0) }.joined()
        let release = WineMetalGLRelease(version: "9.9.9", assetName: "x.tar.gz", sha256: hash, size: 1)
        let library = root.appending(path: "Libraries")

        try RumWineInstaller.installWineMetalGL(from: tarball, release: release, in: library)
        XCTAssertEqual(RumWineInstaller.installedWineMetalGLVersion(in: library), "9.9.9")
        XCTAssertEqual(
            RumWineInstaller.wineMetalGLModuleRoot(in: library)?.standardizedFileURL,
            library.appending(path: "WineMetalGL/module").standardizedFileURL
        )
        try RumWineInstaller.uninstallWineMetalGL(in: library)
        XCTAssertFalse(RumWineInstaller.isWineMetalGLInstalled(in: library))
    }

    func testPinnedReleasePointsAtGitHub() {
        let release = RumWineInstaller.wineMetalGLRelease
        XCTAssertEqual(
            release.downloadURL?.absoluteString,
            "https://github.com/metalsharp/WineMetalGL/releases/download/"
                + "winemetalgl-4.5.2/winemetalgl-4.5.2-x86_64.tar.gz"
        )
        XCTAssertEqual(release.sha256.count, 64)
    }
}

// MARK: - Fixtures

private extension OpenGLRendererTests {
    func write(_ url: URL, _ contents: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }

    func assertFile(_ url: URL, _ contents: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try Data(contentsOf: url)
        XCTAssertEqual(String(bytes: data, encoding: .utf8), contents, file: file, line: line)
    }

    /// A Wine tree whose x86_64 ntdll carries `build`, or has no unix side when `build` is nil.
    func makeEngine(named name: String, build: String?) throws -> WineEngine {
        let wineRoot = root.appending(path: "engine-\(name)")
        try write(wineRoot.appending(path: "bin/wine"), "wine")
        try write(wineRoot.appending(path: "bin/wineserver"), "wineserver")
        if let build {
            try write(wineRoot.appending(path: "lib/wine/x86_64-unix/ntdll.so"), "\0\(build)\0")
        }
        for architecture in ["x86_64-windows", "i386-windows"] {
            try write(
                wineRoot.appending(path: "lib/wine/\(architecture)/opengl32.dll"),
                "engine-\(architecture)-opengl32.dll"
            )
        }
        return WineEngine(
            id: "gcenx:\(name)", name: "Test", version: name, kind: .gcenx,
            wineURL: wineRoot,
            wineBinaryURL: wineRoot.appending(path: "bin/wine"),
            wineserverBinaryURL: wineRoot.appending(path: "bin/wineserver")
        )
    }

    /// A WineMetalGL install folder (`<folder>/module`) whose files name their version.
    @discardableResult
    func makeModule(in folder: URL, version: String) throws -> URL {
        let moduleRoot = folder.appending(path: "module")
        for architecture in ["x86_64-windows", "i386-windows"] {
            for name in ["opengl32.dll", "winemetalgl.dll"] {
                let contents = "\(version)-\(architecture)-\(name)"
                try write(moduleRoot.appending(path: "\(architecture)/\(name)"), contents)
            }
        }
        try write(moduleRoot.appending(path: "x86_64-unix/winemetalgl.so"), "so")
        try write(moduleRoot.appending(path: "x86_64-unix/libwinemetalgl.dylib"), "dylib")
        return moduleRoot
    }

    struct BottleFixture {
        let bottle: Bottle
        let system32: URL
        let syswow64: URL
    }

    func makeBottle() throws -> BottleFixture {
        let bottleURL = root.appending(path: "bottle")
        let system32 = bottleURL.appending(path: "drive_c/windows/system32")
        let syswow64 = bottleURL.appending(path: "drive_c/windows/syswow64")
        try FileManager.default.createDirectory(at: system32, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: syswow64, withIntermediateDirectories: true)
        return BottleFixture(bottle: Bottle(bottleUrl: bottleURL), system32: system32, syswow64: syswow64)
    }

    /// A tarball laid out like a WineMetalGL release: one top folder holding `module/`.
    func makeReleaseArchive() throws -> URL {
        let staging = root.appending(path: "staging")
        try makeModule(in: staging.appending(path: "winemetalgl-9.9.9-x86_64"), version: "z")
        let tarball = root.appending(path: "release.tar.gz")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-czf", tarball.path, "-C", staging.path, "winemetalgl-9.9.9-x86_64"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return tarball
    }
}
