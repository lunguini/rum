//
//  RumWineInstaller+SikarugirSupport.swift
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

extension RumWineInstaller {
    static let sikarugirSupportFolderName = "SikarugirSupport"
    private static let defaultSikarugirWrapperFolder = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Sikarugir/Wrapper")

    /// Find the framework directory from an installed Sikarugir template. The engine archive is
    /// intentionally separate from the template, which owns libinotify and renderer payloads.
    static func sikarugirTemplateFrameworksURL() -> URL? {
        sikarugirTemplateFrameworksURL(in: defaultSikarugirWrapperFolder)
    }

    /// Rum's own copy of the template, else the Sikarugir app's. Only Rum's real library falls back
    /// to the Sikarugir app, so a library elsewhere (a test's) never picks up this Mac's files.
    static func sikarugirTemplateFrameworksURL(for libraryFolder: URL) -> URL? {
        if let managed = managedSikarugirTemplateFrameworksURL(in: libraryFolder) {
            return managed
        }
        guard libraryFolder.standardizedFileURL == RumWineInstaller.libraryFolder.standardizedFileURL else {
            return nil
        }
        return sikarugirTemplateFrameworksURL()
    }

    static func sikarugirTemplateFrameworksURL(in wrapperFolder: URL) -> URL? {
        guard let templates = try? FileManager.default.contentsOfDirectory(
            at: wrapperFolder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return templates
            .filter { $0.pathExtension == "app" && $0.lastPathComponent.hasPrefix("Template-") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            .map { $0.appending(path: "Contents/Frameworks") }
            .first {
                FileManager.default.fileExists(atPath: $0.appending(path: "libinotify.0.dylib").path)
            }
    }

    /// Whether Rum's own template copy is `version` or newer. Templates Rum didn't install (the
    /// Sikarugir app's) don't count, since Rum can't tell or update their version.
    /// A copy without a `renderer` folder (Rum kept only `Frameworks` before 2.0.0-beta.2) counts as
    /// out of date, so it gets replaced once with one that has the template's DXMT.
    static func hasManagedSikarugirTemplate(atLeast version: String, in libraryFolder: URL) -> Bool {
        guard let frameworks = managedSikarugirTemplateFrameworksURL(in: libraryFolder) else { return false }
        let versionDirectory = frameworks.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: versionDirectory.appending(path: "renderer").path) else {
            return false
        }
        let installed = versionDirectory.lastPathComponent
        return installed.localizedStandardCompare(version) != .orderedAscending
    }

    private static func managedSikarugirTemplateFrameworksURL(in libraryFolder: URL) -> URL? {
        let supportFolder = libraryFolder.appending(path: sikarugirSupportFolderName)
        guard let versions = try? FileManager.default.contentsOfDirectory(
            at: supportFolder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return versions
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            .map { $0.appending(path: "Frameworks") }
            .first {
                FileManager.default.fileExists(atPath: $0.appending(path: "libinotify.0.dylib").path)
            }
    }

    static func sikarugirTemplateRendererRoot(
        for backend: GraphicsBackend,
        in wrapperFolder: URL? = nil,
        libraryFolder: URL = RumWineInstaller.libraryFolder
    ) -> URL? {
        let frameworks: URL?
        if let wrapperFolder {
            frameworks = sikarugirTemplateFrameworksURL(in: wrapperFolder)
        } else {
            frameworks = sikarugirTemplateFrameworksURL(for: libraryFolder)
        }
        guard let frameworks else { return nil }
        return sikarugirTemplateRendererRoot(for: backend, frameworks: frameworks)
    }

    /// A template's renderer folder, wherever this template layout keeps it: `SharedSupport/renderer`
    /// in a template app, `renderer` beside Rum's own `Frameworks` copy, or `Frameworks/renderer` in
    /// older templates.
    static func sikarugirTemplateRendererRoot(for backend: GraphicsBackend, frameworks: URL) -> URL? {
        let rendererName: String
        switch backend {
        case .dxmt:
            rendererName = "dxmt"
        case .d3dmetal:
            rendererName = "d3dmetal"
        case .wineD3D, .dxvk:
            return nil
        }
        let contents = frameworks.deletingLastPathComponent()
        return [
            contents.appending(path: "SharedSupport/renderer"),
            contents.appending(path: "renderer"),
            frameworks.appending(path: "renderer")
        ]
        .map { $0.appending(path: rendererName) }
        .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
