//
//  RumWineInstaller+SikarugirSupportInstaller.swift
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

public struct SikarugirTemplateRelease: Identifiable, Equatable, Sendable {
    public let version: String
    public let downloadURL: URL
    public let assetName: String
    public let size: Int
    /// The SHA-256 GitHub publishes for the asset; nil when it has none.
    public var sha256: String?

    public var id: String { version }
}

extension RumWineInstaller {
    private static let sikarugirWrapperReleasesURL = "https://api.github.com/repos/Sikarugir-App/Wrapper/releases"

    public static func fetchLatestSikarugirTemplateRelease() async -> SikarugirTemplateRelease? {
        guard let url = URL(string: sikarugirWrapperReleasesURL) else { return nil }

        do {
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, _) = try await URLSession.shared.data(for: request)
            let releases = try JSONDecoder().decode([GcenxRelease].self, from: data)
            return availableSikarugirTemplateReleases(from: releases).first
        } catch {
            print("Failed to fetch Sikarugir template release: \(error)")
        }

        return nil
    }

    public static func availableSikarugirTemplateReleases(
        from releases: [GcenxRelease]
    ) -> [SikarugirTemplateRelease] {
        releases
            .flatMap { release in
                release.assets.compactMap { asset -> SikarugirTemplateRelease? in
                    let name = asset.name
                    guard name.lowercased().hasPrefix("template-"),
                          name.lowercased().hasSuffix(".tar.xz"),
                          let downloadURL = URL(string: asset.browserDownloadUrl) else {
                        return nil
                    }
                    return SikarugirTemplateRelease(
                        version: name.replacingOccurrences(of: ".tar.xz", with: ""),
                        downloadURL: downloadURL,
                        assetName: name,
                        size: asset.size,
                        sha256: asset.sha256
                    )
                }
            }
            .reduce(into: [SikarugirTemplateRelease]()) { result, release in
                guard !result.contains(where: { $0.version == release.version }) else { return }
                result.append(release)
            }
            .sorted { $0.version.localizedStandardCompare($1.version) == .orderedDescending }
    }

    /// Install a Sikarugir engine and ensure its template-owned support libraries are available.
    /// Existing external Sikarugir templates are reused; otherwise the latest official template
    /// is downloaded only as a user-requested engine installation dependency.
    public static func installSikarugirEngine(
        from tarball: URL,
        version: String,
        activate: Bool = false,
        in libraryFolder: URL = RumWineInstaller.libraryFolder
    ) async throws {
        // Newer engines can need newer support libraries than an old template provides (Wine 11
        // builds die on start with template 1.0.5), so keep Rum's own copy at the latest template
        // rather than settling for any template already on disk.
        let latestTemplate = await fetchLatestSikarugirTemplateRelease()
        if let latestTemplate, !hasManagedSikarugirTemplate(atLeast: latestTemplate.version, in: libraryFolder) {
            let templateTarball = try await downloadVerified(latestTemplate)
            defer { try? FileManager.default.removeItem(at: templateTarball) }
            try await installSikarugirSupport(
                from: templateTarball,
                version: latestTemplate.version,
                in: libraryFolder
            )
        } else if latestTemplate == nil, sikarugirTemplateFrameworksURL(for: libraryFolder) == nil {
            throw WineManagerError.sikarugirSupportNotInstalled
        }

        try await install(
            from: tarball,
            version: version,
            kind: .sikarugir,
            activate: activate,
            in: libraryFolder
        )

        // Make the engine resolve its @rpath libraries without relying on DYLD_* surviving into
        // the process, which SIP prevents whenever Wine is reached through a system shell.
        linkSikarugirSupportLibraries(in: libraryFolder)
    }

    public static func installSikarugirSupport(
        from tarball: URL,
        version: String,
        in libraryFolder: URL = RumWineInstaller.libraryFolder
    ) async throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "Rum-Sikarugir-Template-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try Tar.untarXZ(tarBall: tarball, toURL: temporaryDirectory)
        let contents = try FileManager.default.contentsOfDirectory(
            at: temporaryDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        guard let app = contents.first(where: { $0.pathExtension == "app" }) else {
            throw WineManagerError.invalidGraphicsRuntimeArchive("Sikarugir template")
        }
        let frameworks = app.appending(path: "Contents/Frameworks")
        guard FileManager.default.fileExists(atPath: frameworks.appending(path: "libinotify.0.dylib").path) else {
            throw WineManagerError.invalidGraphicsRuntimeArchive("Sikarugir template")
        }

        let supportVersion = sanitizedSupportVersion(version)
        let destination = libraryFolder
            .appending(path: sikarugirSupportFolderName)
            .appending(path: supportVersion)
            .appending(path: "Frameworks")
        let versionDirectory = destination.deletingLastPathComponent()
        let supportFolder = versionDirectory.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true)
        let backup = supportFolder
            .appending(path: ".backup-\(UUID().uuidString)")
        if FileManager.default.fileExists(atPath: versionDirectory.path) {
            try FileManager.default.moveItem(
                at: versionDirectory,
                to: backup
            )
        }

        do {
            try FileManager.default.createDirectory(at: versionDirectory, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: frameworks, to: destination)
            try storeTemplateRenderers(from: app, in: versionDirectory)
            try? FileManager.default.removeItem(at: backup)
        } catch {
            try? FileManager.default.removeItem(at: versionDirectory)
            if FileManager.default.fileExists(atPath: backup.path) {
                try? FileManager.default.moveItem(
                    at: backup,
                    to: versionDirectory
                )
            }
            throw error
        }

        try? FileManager.default.removeItem(at: tarball)

        // A new template moves the support libraries, so re-point every engine's symlinks at it.
        linkSikarugirSupportLibraries(in: libraryFolder)
    }

    private static func sanitizedSupportVersion(_ version: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let result = version.unicodeScalars.reduce(into: "") { result, scalar in
            result.append(allowed.contains(scalar) ? Character(String(scalar)) : "-")
        }
        return result.isEmpty || result == "." || result == ".." ? UUID().uuidString : result
    }
}

extension RumWineInstaller {
    /// Keep the DXMT build Sikarugir pairs with its engines; its Wine 11 needs it for apps that
    /// present across processes, like Steam. The template's D3DMetal stays behind: Rum doesn't
    /// download Apple's runtime. The `renderer` folder is created even when the template has no DXMT,
    /// which marks the copy as complete so it isn't downloaded again.
    static func storeTemplateRenderers(from app: URL, in versionDirectory: URL) throws {
        let renderer = versionDirectory.appending(path: "renderer")
        try FileManager.default.createDirectory(at: renderer, withIntermediateDirectories: true)
        let templateDXMT = app.appending(path: "Contents/SharedSupport/renderer/dxmt")
        if FileManager.default.fileExists(atPath: templateDXMT.path) {
            try FileManager.default.moveItem(at: templateDXMT, to: renderer.appending(path: "dxmt"))
        }
    }

    /// Bring Rum's Sikarugir template up to date when a Sikarugir engine is installed but the
    /// template is older than the latest, or was stored without its DXMT. Runs once at launch, in
    /// the background; a failure leaves things as they were.
    public static func refreshSikarugirTemplateIfNeeded(in libraryFolder: URL = libraryFolder) async {
        guard installedWineEngines(in: libraryFolder).contains(where: { $0.kind == .sikarugir }),
              let latest = await fetchLatestSikarugirTemplateRelease(),
              !hasManagedSikarugirTemplate(atLeast: latest.version, in: libraryFolder) else { return }
        do {
            let archive = try await downloadVerified(latest)
            try await installSikarugirSupport(from: archive, version: latest.version, in: libraryFolder)
            linkSikarugirSupportLibraries(in: libraryFolder)
        } catch {
            Logger.wineKit.error("Couldn't refresh the Sikarugir template: \(error.localizedDescription)")
        }
    }
}
