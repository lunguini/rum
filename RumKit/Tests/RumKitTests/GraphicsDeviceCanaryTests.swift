//
//  GraphicsDeviceCanaryTests.swift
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

import XCTest
@testable import RumKit

final class GraphicsDeviceCanaryTests: XCTestCase {
    /// Opt in with a Windows probe built from scripts/d3d11-device-canary.go.
    /// Uses Rum's actual launch path, but only a disposable prefix.
    func testHardwareDeviceWithSelectedRenderer() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let executable = environment["RUM_D3D11_CANARY_EXE"],
              let engineID = environment["RUM_D3D11_CANARY_ENGINE_ID"] else {
            throw XCTSkip("Set RUM_D3D11_CANARY_EXE and RUM_D3D11_CANARY_ENGINE_ID for a live device check.")
        }
        let root = FileManager.default.temporaryDirectory.appending(path: "RumDeviceCanary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: root)
        bottle.settings.wineEngineID = engineID
        bottle.settings.graphicsBackend = GraphicsBackend(
            rawValue: environment["RUM_D3D11_CANARY_BACKEND"] ?? "dxmt"
        ) ?? .dxmt
        bottle.settings.architecture = .win64
        let result = root.appending(path: "device-result.txt")
        do {
            try await Wine.runProgram(
                at: URL(fileURLWithPath: executable), args: ["Z:" + result.path], bottle: bottle
            )
            XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "PASS")
        } catch {
            try? await Wine.killBottleAndWait(bottle: bottle)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        try await Wine.killBottleAndWait(bottle: bottle)
        try FileManager.default.removeItem(at: root)
    }

    /// Opt in with `make vulkan-canary`. Every installed engine must give 32- and 64-bit programs a
    /// Vulkan device, through Rum's actual launch path. RUM_VULKAN_CANARY_ENGINE_ID limits it to one
    /// engine; RUM_VULKAN_CANARY_DRIVER tries another driver manifest.
    func testVulkanDeviceOnInstalledEngines() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["RUM_VULKAN_CANARY_DIR"] else {
            throw XCTSkip("Run `make vulkan-canary` for a live Vulkan check.")
        }
        let engines = RumWineInstaller.installedWineEngines().filter { engine in
            engine.isAvailable && environment["RUM_VULKAN_CANARY_ENGINE_ID"].map { $0 == engine.id } ?? true
        }
        XCTAssertFalse(engines.isEmpty, "No Wine engine to check")
        let driver = environment["RUM_VULKAN_CANARY_DRIVER"].map { ["VK_DRIVER_FILES": $0] } ?? [:]

        // Side by side, since each engine first has to create a bottle.
        let failures = await withTaskGroup(of: [String].self) { group in
            for engine in engines {
                group.addTask { await Self.vulkanFailures(on: engine, probes: folder, environment: driver) }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        XCTAssertEqual(failures, [])
    }

    private static func vulkanFailures(
        on engine: WineEngine, probes: String, environment: [String: String]
    ) async -> [String] {
        let root = FileManager.default.temporaryDirectory.appending(path: "RumVulkanCanary-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bottle = Bottle(bottleUrl: root)
        bottle.settings.wineEngineID = engine.id
        bottle.settings.graphicsBackend = .wineD3D
        bottle.settings.architecture = .win64
        var failures: [String] = []
        do {
            try await createPrefixQuietly(for: bottle, engine: engine)
            for architecture in ["386", "amd64"] {
                let result = root.appending(path: "vulkan-\(architecture).txt")
                var launchError = "no error from the launch"
                do {
                    try await Wine.runProgram(
                        at: URL(fileURLWithPath: probes).appending(path: "vulkan-\(architecture).exe"),
                        args: ["Z:" + result.path], bottle: bottle, environment: environment
                    )
                } catch {
                    launchError = String(describing: error)
                }
                let outcome = (try? String(contentsOf: result, encoding: .utf8))
                    ?? "the probe wrote no result: \(launchError)"
                print("Vulkan canary: \(engine.id) \(architecture): \(outcome)")
                if outcome != "PASS" { failures.append("\(engine.id) \(architecture): \(outcome)") }
            }
        } catch {
            failures.append("\(engine.id): \(error)")
        }
        try? await Wine.killBottleAndWait(bottle: bottle)
        try? FileManager.default.removeItem(at: root)
        return failures
    }

    /// What Rum does on a bottle's first launch, without Wine's progress window or its offers to
    /// install Mono and Gecko.
    private static func createPrefixQuietly(for bottle: Bottle, engine: WineEngine) async throws {
        var environment = Wine.prefixInitializationEnvironment(for: bottle, engine: engine)
        environment["WINEBOOT_HIDE_DIALOG"] = "1"
        environment["WINEDLLOVERRIDES"] = [environment["WINEDLLOVERRIDES"], "mscoree,mshtml="]
            .compactMap { $0 }.joined(separator: ";")
        let process = Process()
        process.executableURL = engine.wineBinaryURL
        process.arguments = ["wineboot", "-u"]
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        guard status == 0 else { throw WineLaunchFailure.processExited(status: status, logURL: bottle.url) }
        try WinePrefixStateStore.recordInitialization(for: bottle, engine: engine)
    }
}
