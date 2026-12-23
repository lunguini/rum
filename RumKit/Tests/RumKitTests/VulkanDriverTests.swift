//
//  VulkanDriverTests.swift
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
import XCTest
@testable import RumKit

final class VulkanDriverTests: XCTestCase {
    private var library: URL!
    private var frameworks: URL!
    private var gstreamerDriver: URL!

    override func setUpWithError() throws {
        library = FileManager.default.temporaryDirectory.appending(path: "RumVulkan-\(UUID().uuidString)")
        frameworks = library.appending(path: "SikarugirSupport/Template-1.0.31/Frameworks")
        gstreamerDriver = frameworks.appending(path: "GStreamer.framework/Versions/1.0/lib/libMoltenVK.dylib")
        try makeFile(frameworks.appending(path: "libinotify.0.dylib"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: library)
    }

    /// Template 1.0.31: `libMoltenVK.dylib` is the Vulkan loader, which finds no driver by itself.
    func testLoaderNamedMoltenVKIsNotTakenForADriver() throws {
        try makeLoader()
        try makeFile(gstreamerDriver)

        XCTAssertEqual(try manifestDriver(), gstreamerDriver.resolvingSymlinksInPath())
    }

    func testTemplatesOwnMoltenVKIsPreferred() throws {
        try makeFile(frameworks.appending(path: "libvulkan.1.dylib"))
        let own = frameworks.appending(path: "libMoltenVK.dylib")
        try makeFile(own)
        try makeFile(gstreamerDriver)

        XCTAssertEqual(try manifestDriver(), own.resolvingSymlinksInPath())
    }

    func testTemplateWithoutLoaderNeedsNoManifest() throws {
        try makeFile(frameworks.appending(path: "libMoltenVK.dylib"))

        XCTAssertEqual(environment(), [:])
    }

    func testTemplateWithoutDriverSetsNothing() throws {
        try makeLoader()

        XCTAssertNil(RumWineInstaller.sikarugirVulkanDriverURL(inFrameworks: frameworks))
        XCTAssertEqual(environment(), [:])
    }

    func testManifestFollowsATemplateUpdate() throws {
        try makeLoader()
        try makeFile(gstreamerDriver)
        _ = try manifestDriver()

        frameworks = library.appending(path: "SikarugirSupport/Template-1.0.32/Frameworks")
        try makeLoader()
        let updated = frameworks.appending(path: "GStreamer.framework/Versions/1.0/lib/libMoltenVK.dylib")
        try makeFile(updated)

        XCTAssertEqual(try manifestDriver(), updated.resolvingSymlinksInPath())
    }

    /// The loader hides portability drivers from programs that don't ask for them.
    func testManifestDoesNotDeclareAPortabilityDriver() throws {
        try makeLoader()
        try makeFile(gstreamerDriver)
        let manifest = try XCTUnwrap(environment()["VK_DRIVER_FILES"])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: manifest)))
        let driver = try XCTUnwrap((json as? [String: Any])?["ICD"] as? [String: Any])

        XCTAssertNil(driver["is_portability_driver"])
        XCTAssertNotNil(driver["api_version"])
    }

    func testOnlySikarugirLaunchesGetTheDriver() throws {
        try makeLoader()
        try makeFile(gstreamerDriver)
        for kind in [WineEngineKind.sikarugir, .gcenx] {
            let version = kind == .sikarugir ? "WS12WineSikarugir11.0_1" : "11.21"
            let root = library.appending(path: "WineBuilds")
                .appending(path: RumWineInstaller.managedWineDirectoryName(for: version, kind: kind))
            try makeFile(root.appending(path: "Wine/bin/wine"))
            try makeFile(root.appending(path: "Wine/bin/wineserver"))
            let id = WineEngine.managedID(kind: kind, version: version)
            try RumWineInstaller.writeEngineMetadata(
                InstalledWineEngineMetadata(id: id, name: kind.displayName, version: version, kind: kind), at: root
            )
            XCTAssertNotNil(RumWineInstaller.wineEngine(withID: id, in: library))

            for backend in GraphicsBackend.allCases {
                let launch = RumWineInstaller.graphicsEnvironment(for: backend, engineID: id, in: library)
                XCTAssertEqual(launch["VK_DRIVER_FILES"] != nil, kind == .sikarugir, "\(kind) \(backend)")
            }
        }
    }

    /// Gcenx's MoltenVK works for 64-bit programs only, so just 32-bit ones get another driver.
    func testGcenxGives32BitProgramsTheGStreamerDriver() throws {
        let game = library.appending(path: "game.exe"), game64 = library.appending(path: "game64.exe")
        try makeProgram(game, magic: 0x10B)
        try makeProgram(game64, magic: 0x20B)
        let engine = makeEngine(kind: .gcenx)
        let driver = engine.wineURL.appending(path: "lib/GStreamer.framework/Versions/1.0/lib/libMoltenVK.dylib")
        try makeFile(engine.wineURL.appending(path: "lib/libMoltenVK.dylib"))
        XCTAssertEqual(vulkan(game, engine), [:], "Its own MoltenVK is the one that fails")

        try makeFile(driver)
        XCTAssertEqual(try driverNamed(by: vulkan(game, engine)), driver.resolvingSymlinksInPath())
        XCTAssertEqual(vulkan(game64, engine), [:])
        XCTAssertEqual(vulkan(library.appending(path: "notes.txt"), engine), [:])
        XCTAssertEqual(vulkan(game, makeEngine(kind: .crossOver)), [:])
    }

    /// Gcenx builds before 11.21 have no GStreamer framework.
    func testOlderGcenxBuildsBorrowTheTemplatesDriver() throws {
        try makeFile(gstreamerDriver)
        let game = library.appending(path: "game.exe")
        try makeProgram(game, magic: 0x10B)

        let environment = vulkan(game, makeEngine(kind: .gcenx))
        XCTAssertEqual(try driverNamed(by: environment), gstreamerDriver.resolvingSymlinksInPath())
    }

    /// The template Rum has on this Mac must offer a driver.
    func testInstalledTemplateHasADriver() throws {
        guard let installed = RumWineInstaller.sikarugirTemplateFrameworksURL(for: RumWineInstaller.libraryFolder)
        else { throw XCTSkip("No Sikarugir template is installed.") }

        XCTAssertNotNil(RumWineInstaller.sikarugirVulkanDriverURL(inFrameworks: installed))
    }

    private func environment() -> [String: String] {
        RumWineInstaller.sikarugirVulkanEnvironment(frameworks: frameworks, libraryFolder: library)
    }

    private func vulkan(_ program: URL, _ engine: WineEngine) -> [String: String] {
        RumWineInstaller.vulkanEnvironment(forProgramAt: program, engine: engine, libraryFolder: library)
    }

    private func manifestDriver() throws -> URL {
        try driverNamed(by: environment())
    }

    private func driverNamed(by environment: [String: String]) throws -> URL {
        let manifest = try XCTUnwrap(environment["VK_DRIVER_FILES"])
        let data = try Data(contentsOf: URL(fileURLWithPath: manifest))
        let path = try JSONDecoder().decode(VulkanDriverManifest.self, from: data).driver.libraryPath
        return URL(fileURLWithPath: path).resolvingSymlinksInPath()
    }

    private func makeEngine(kind: WineEngineKind) -> WineEngine {
        let root = library.appending(path: "WineBuilds/\(kind.rawValue)/Wine")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return WineEngine(
            id: kind.rawValue, name: kind.displayName, version: "1", kind: kind, wineURL: root,
            wineBinaryURL: root.appending(path: "bin/wine"),
            wineserverBinaryURL: root.appending(path: "bin/wineserver")
        )
    }

    /// The least a Windows program needs to show whether it's 32-bit (0x10B) or 64-bit (0x20B).
    private func makeProgram(_ url: URL, magic: UInt16) throws {
        var data = Data(count: 512)
        data[0x3C] = 0x40
        data.replaceSubrange(0x40..<0x44, with: [0x50, 0x45, 0, 0])
        data[0x54] = 0xE0
        data[0x58] = UInt8(magic & 0xFF)
        data[0x59] = UInt8(magic >> 8)
        try data.write(to: url)
    }

    private func makeLoader() throws {
        try makeFile(frameworks.appending(path: "libvulkan.1.4.363.dylib"))
        for name in ["libvulkan.1.dylib", "libMoltenVK.dylib"] {
            try FileManager.default.createSymbolicLink(
                atPath: frameworks.appending(path: name).path, withDestinationPath: "libvulkan.1.4.363.dylib"
            )
        }
    }

    private func makeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: url.path, contents: Data())
    }
}
