//
//  RumWineInstaller+VulkanDriver.swift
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

/// Sikarugir's templates used to ship MoltenVK as `libMoltenVK.dylib`. Newer ones ship Khronos'
/// Vulkan loader under that name, and the loader finds no driver by itself: every Vulkan program
/// failed with `VK_ERROR_INCOMPATIBLE_DRIVER`. Rum names the driver in a manifest instead.
extension RumWineInstaller {
    static let vulkanDriverManifestName = "vulkan-driver.json"

    /// The Vulkan driver a Sikarugir engine should use from the template, or nil when there is none.
    ///
    /// This is the template's own MoltenVK if it has a real one, else the copy in its GStreamer
    /// framework. Not its KosmicKrisp driver, which couldn't create a device for GlideVK.
    static func sikarugirVulkanDriverURL(inFrameworks frameworks: URL) -> URL? {
        sikarugirLibrarySearchPaths(inFrameworks: frameworks)
            .map { $0.appending(path: "libMoltenVK.dylib") }
            .first {
                FileManager.default.fileExists(atPath: $0.path)
                    && !$0.resolvingSymlinksInPath().lastPathComponent.hasPrefix("libvulkan")
            }
    }

    /// Points the template's Vulkan loader at a driver. Empty for templates without the loader,
    /// whose engines open MoltenVK directly.
    static func sikarugirVulkanEnvironment(frameworks: URL, libraryFolder: URL) -> [String: String] {
        guard FileManager.default.fileExists(atPath: frameworks.appending(path: "libvulkan.1.dylib").path) else {
            return [:]
        }
        guard let driver = sikarugirVulkanDriverURL(inFrameworks: frameworks) else {
            Logger.wineKit.error("The Sikarugir template has no usable Vulkan driver: \(frameworks.path)")
            return [:]
        }
        do {
            let folder = libraryFolder.appending(path: sikarugirSupportFolderName)
            return ["VK_DRIVER_FILES": try writeVulkanDriverManifest(for: driver, in: folder).path]
        } catch {
            Logger.wineKit.error("Couldn't write the Vulkan driver manifest: \(error.localizedDescription)")
            return [:]
        }
    }

    /// What a 32-bit program needs on a Gcenx engine; empty for any other program or engine.
    ///
    /// Wine gives 32-bit programs Vulkan memory below 4 GB by handing the driver its own, which the
    /// MoltenVK 1.4.0 in Gcenx's builds says it supports and then refuses. The older MoltenVK in the
    /// GStreamer framework accepts it: the engine's own copy, or the Sikarugir template's. 64-bit
    /// programs keep the engine's newer driver, which works for them.
    static func vulkanEnvironment(
        forProgramAt programURL: URL, engine: WineEngine, libraryFolder: URL = libraryFolder
    ) -> [String: String] {
        guard engine.kind == .gcenx, (try? PEFile(url: programURL))?.architecture == .x32 else { return [:] }
        let library = engine.wineURL.appending(path: "lib")
        let driver = gstreamerVulkanDriverURL(in: library)
            ?? sikarugirTemplateFrameworksURL(for: libraryFolder).flatMap(gstreamerVulkanDriverURL(in:))
        guard let driver else {
            Logger.wineKit.error("No Vulkan driver for 32-bit programs on \(engine.id)")
            return [:]
        }
        do {
            // Beside the engine's own metadata, so it goes when the engine does.
            let folder = engine.wineURL.deletingLastPathComponent()
            return ["VK_DRIVER_FILES": try writeVulkanDriverManifest(for: driver, in: folder).path]
        } catch {
            Logger.wineKit.error("Couldn't write the Vulkan driver manifest: \(error.localizedDescription)")
            return [:]
        }
    }

    private static func gstreamerVulkanDriverURL(in folder: URL) -> URL? {
        sikarugirLibrarySearchPaths(inFrameworks: folder).dropFirst()
            .map { $0.appending(path: "libMoltenVK.dylib") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Written on launch rather than on install, so existing installs get it and a template update
    /// can't leave it pointing at a removed version. Unchanged manifests are left alone.
    private static func writeVulkanDriverManifest(for driver: URL, in folder: URL) throws -> URL {
        let manifest = folder.appending(path: vulkanDriverManifestName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(VulkanDriverManifest(libraryPath: driver.path))
        if (try? Data(contentsOf: manifest)) != data {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: manifest, options: .atomic)
        }
        return manifest
    }
}

/// The Vulkan loader's driver manifest. It leaves out `is_portability_driver`: the loader hides such
/// drivers from programs that don't ask for them, and Windows programs don't.
struct VulkanDriverManifest: Codable, Equatable {
    var fileFormatVersion = "1.0.0"
    var driver: VulkanDriverManifestEntry

    enum CodingKeys: String, CodingKey {
        case fileFormatVersion = "file_format_version"
        case driver = "ICD"
    }

    init(libraryPath: String) {
        driver = VulkanDriverManifestEntry(libraryPath: libraryPath, apiVersion: "1.2.0")
    }
}

struct VulkanDriverManifestEntry: Codable, Equatable {
    var libraryPath: String
    var apiVersion: String

    enum CodingKeys: String, CodingKey {
        case libraryPath = "library_path"
        case apiVersion = "api_version"
    }
}
