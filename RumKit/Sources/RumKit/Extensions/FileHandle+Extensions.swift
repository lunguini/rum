//
//  FileHandle+Extensions.swift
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

extension FileHandle {
    func extract<T>(_ type: T.Type, offset: UInt64 = 0) -> T? {
        do {
            try self.seek(toOffset: offset)
            // A short read (at EOF) must not be loaded: it would read past the buffer.
            if let data = try self.read(upToCount: MemoryLayout<T>.size), data.count == MemoryLayout<T>.size {
                return data.withUnsafeBytes { $0.loadUnaligned(as: T.self) }
            } else {
                return nil
            }
        } catch {
            return nil
        }
    }

    /// Up to `count` bytes at `offset`: fewer at the end of the file, none on error.
    func bytes(count: Int, offset: UInt64) -> Data {
        guard count > 0, (try? seek(toOffset: offset)) != nil else { return Data() }
        return (try? read(upToCount: count)) ?? Data()
    }

    func write(line: String) {
        do {
            guard let data = line.data(using: .utf8) else { return }
            try write(contentsOf: data)
        } catch {
            Logger.wineKit.info("Failed to write line: \(error)")
        }
    }

    // swiftlint:disable line_length
    func writeApplicaitonInfo() {
        var header = String()
        let macOSVersion = ProcessInfo.processInfo.operatingSystemVersion

        header += "Rum Version: \(Bundle.rumVersion)\n"
        header += "Date: \(ISO8601DateFormatter().string(from: Date.now))\n"
        header += "macOS Version: \(macOSVersion.majorVersion).\(macOSVersion.minorVersion).\(macOSVersion.patchVersion)\n\n"
        write(line: header)
    }
    // swiftlint:enable line_length

    func writeInfo(for process: Process) {
        var header = String()

        if let arguments = process.arguments {
            header += "Arguments: \(arguments.joined(separator: " "))\n\n"
        }

        if let environment = process.environment, !environment.isEmpty {
            header += "Environment:\n\(environment as AnyObject)\n\n"
        }

        write(line: header)
    }

    func writeInfo(for bottle: Bottle, graphicsBackend: GraphicsBackend? = nil) {
        let graphicsBackend = graphicsBackend ?? bottle.settings.graphicsBackend
        var header = String()
        header += "Bottle Name: \(bottle.settings.name)\n"
        header += "Bottle URL: \(bottle.url.path)\n\n"

        if let installedVersion = RumWineInstaller.installedWineVersion() {
            header += "Global Default Engine: \(installedVersion)\n"
        }
        if let engine = try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID) {
            header += "Wine Engine: \(engine.displayName)\n"
            header += "Wine Engine ID: \(engine.id)\n"
        } else if let engineID = bottle.settings.wineEngineID {
            header += "Wine Engine: unavailable\n"
            header += "Wine Engine ID: \(engineID)\n"
        } else {
            header += "Wine Engine: global default\n"
        }
        header += "Bottle Created With Wine: \(bottle.settings.wineVersion)\n"
        header += "Windows Version: \(bottle.settings.windowsVersion)\n"
        header += "Architecture: \(bottle.settings.architecture.rawValue)\n"
        header += "Graphics Backend: \(graphicsBackend.rawValue)\n"
        header += openGLInfo(for: bottle)
        header += vulkanInfo(for: bottle)
        header += "Enhanced Sync: \(bottle.settings.enhancedSync)\n\n"

        header += "Metal HUD: \(bottle.settings.metalHud)\n"
        header += "Metal Trace: \(bottle.settings.metalTrace)\n\n"

        if graphicsBackend == .dxvk {
            header += "DXVK Async: \(bottle.settings.dxvkAsync)\n"
            header += "DXVK HUD: \(bottle.settings.dxvkHud)\n"
            let frameRate = bottle.settings.dxvkFrameRate
            header += "DXVK Frame Rate: \(frameRate > 0 ? String(frameRate) : "unlimited")\n\n"
        }

        write(line: header)
    }
}

extension FileHandle {
    /// Says which Vulkan driver a Sikarugir engine gets; other engines bring their own.
    func vulkanInfo(for bottle: Bottle) -> String {
        guard let engine = try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID),
              engine.kind == .sikarugir,
              let frameworks = RumWineInstaller.sikarugirTemplateFrameworksURL(
                for: RumWineInstaller.libraryFolder
              ) else { return "" }
        let driver = RumWineInstaller.sikarugirVulkanDriverURL(inFrameworks: frameworks)
        return "Vulkan Driver: \(driver?.path ?? "none found, Vulkan programs will fail")\n"
    }

    /// Says which OpenGL a launch gets, and why when it isn't the one the bottle asks for.
    func openGLInfo(for bottle: Bottle) -> String {
        let requested = bottle.settings.openGLRenderer
        let engine = try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        let effective = Wine.effectiveOpenGLRenderer(for: bottle.settings, engine: engine)
        var line = "OpenGL Renderer: \(effective.displayName)"
        if effective == .wineMetalGL, let version = RumWineInstaller.installedWineMetalGLVersion() {
            line += " \(version)"
        }
        if effective != requested {
            let reason = RumWineInstaller.isWineMetalGLInstalled()
                ? RumWineInstaller.openGLRendererAvailability(requested, engine: engine).reason ?? "unavailable"
                : "WineMetalGL is not installed"
            line += " (bottle asks for \(requested.displayName): \(reason))"
        }
        return line + "\n"
    }
}
