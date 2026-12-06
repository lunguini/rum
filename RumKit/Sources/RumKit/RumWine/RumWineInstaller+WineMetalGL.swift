//
//  RumWineInstaller+WineMetalGL.swift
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

/// A WineMetalGL build Rum knows how to install.
public struct WineMetalGLRelease: Equatable, Sendable {
    public let version: String
    public let assetName: String
    public let sha256: String
    public let size: Int

    public var downloadURL: URL? {
        URL(string: "https://github.com/metalsharp/WineMetalGL/releases/download/"
            + "winemetalgl-\(version)/\(assetName)")
    }

    public init(version: String, assetName: String, sha256: String, size: Int) {
        self.version = version
        self.assetName = assetName
        self.sha256 = sha256
        self.size = size
    }
}

struct InstalledWineMetalGLMetadata: Codable, Equatable, Sendable {
    let version: String
}

public enum WineMetalGLError: Error, LocalizedError, Equatable {
    case checksumMismatch(expected: String, actual: String)
    case invalidArchive
    case invalidDownloadURL

    public var errorDescription: String? {
        switch self {
        case .checksumMismatch(let expected, let actual):
            return String(localized: """
                The WineMetalGL download is damaged or was changed (expected SHA-256 \(expected), got \(actual)).
                """, bundle: .rumKit, comment: "Download error: two checksums")
        case .invalidArchive:
            return String(localized: "The WineMetalGL download does not contain the Wine module.", bundle: .rumKit,
                comment: "Download error")
        case .invalidDownloadURL:
            return String(localized: "The WineMetalGL download address is invalid.", bundle: .rumKit,
                comment: "Download error")
        }
    }
}

extension RumWineInstaller {
    /// WineMetalGL (https://github.com/metalsharp/WineMetalGL, LGPL-3.0-or-later) replaces Wine's
    /// opengl32 with OpenGL 1.0–4.6 implemented on Metal. Rum pins a release it has tested, with
    /// the checksum from that release's SHA256SUMS.txt, so an install is always the same bytes.
    public static let wineMetalGLRelease = WineMetalGLRelease(
        version: "4.5.2",
        assetName: "winemetalgl-4.5.2-x86_64.tar.gz",
        sha256: "01509b0c19bf3b7f92ef35e2352faaa84ee242cdb8b08c7dbb42bd023b4d0423",
        size: 9_530_327
    )

    /// The Wine module is built against Wine 11's unix interface and does not load in older Wines.
    static let wineMetalGLMinimumWineMajorVersion = 11
    private static let wineMetalGLFolderName = "WineMetalGL"
    private static let wineMetalGLMetadataFileName = "version.json"

    static func wineMetalGLFolder(in libraryFolder: URL) -> URL {
        libraryFolder.appending(path: wineMetalGLFolderName)
    }

    /// The installed module: `x86_64-unix`, `x86_64-windows` and `i386-windows`, laid out like
    /// Wine's own `lib/wine`, so this folder can go on `WINEDLLPATH` as it is.
    public static func wineMetalGLModuleRoot(in libraryFolder: URL = libraryFolder) -> URL? {
        let root = wineMetalGLFolder(in: libraryFolder).appending(path: "module")
        return isWineMetalGLModule(root) ? root : nil
    }

    public static func isWineMetalGLInstalled(in libraryFolder: URL = libraryFolder) -> Bool {
        wineMetalGLModuleRoot(in: libraryFolder) != nil
    }

    public static func installedWineMetalGLVersion(in libraryFolder: URL = libraryFolder) -> String? {
        guard isWineMetalGLInstalled(in: libraryFolder) else { return nil }
        let metadataURL = wineMetalGLFolder(in: libraryFolder).appending(path: wineMetalGLMetadataFileName)
        guard let data = try? Data(contentsOf: metadataURL),
              let metadata = try? JSONDecoder().decode(InstalledWineMetalGLMetadata.self, from: data) else {
            return String(localized: "Installed", bundle: .rumKit,
                comment: "Shown for WineMetalGL’s version when it is unknown")
        }
        return metadata.version
    }

    /// Whether the installed runtime is older than the one this Rum ships with.
    public static func isWineMetalGLUpdateAvailable(in libraryFolder: URL = libraryFolder) -> Bool {
        guard let installed = installedWineMetalGLVersion(in: libraryFolder) else { return false }
        return installed != wineMetalGLRelease.version
    }

    /// Download, verify and install the pinned release.
    public static func downloadAndInstallWineMetalGL(
        in libraryFolder: URL = libraryFolder
    ) async throws {
        let release = wineMetalGLRelease
        guard let url = release.downloadURL else { throw WineMetalGLError.invalidDownloadURL }
        // The pinned checksum is checked again when installing, which tests rely on.
        let tarball = try await downloadVerified(from: url, sha256: release.sha256, name: release.assetName)
        defer { try? FileManager.default.removeItem(at: tarball) }
        try installWineMetalGL(from: tarball, release: release, in: libraryFolder)
    }

    /// Install a downloaded release archive after checking it against the release's checksum.
    /// The previous install stays in place until the new one is complete.
    static func installWineMetalGL(
        from tarball: URL,
        release: WineMetalGLRelease,
        in libraryFolder: URL
    ) throws {
        let actual = try sha256OfFile(at: tarball)
        guard actual == release.sha256 else {
            throw WineMetalGLError.checksumMismatch(expected: release.sha256, actual: actual)
        }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appending(path: "Rum-WineMetalGL-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try Tar.untar(tarBall: tarball, toURL: temporaryDirectory)
        guard let extractedRoot = findWineMetalGLPackageRoot(in: temporaryDirectory) else {
            throw WineMetalGLError.invalidArchive
        }
        let metadata = try JSONEncoder().encode(InstalledWineMetalGLMetadata(version: release.version))
        try metadata.write(to: extractedRoot.appending(path: wineMetalGLMetadataFileName), options: .atomic)

        let destination = wineMetalGLFolder(in: libraryFolder)
        try FileManager.default.createDirectory(at: libraryFolder, withIntermediateDirectories: true)
        let backup = libraryFolder.appending(path: ".WineMetalGL-backup-\(UUID().uuidString)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.moveItem(at: destination, to: backup)
        }
        do {
            try FileManager.default.moveItem(at: extractedRoot, to: destination)
            try? FileManager.default.removeItem(at: backup)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            if FileManager.default.fileExists(atPath: backup.path) {
                try? FileManager.default.moveItem(at: backup, to: destination)
            }
            throw error
        }
    }

    public static func uninstallWineMetalGL(in libraryFolder: URL = libraryFolder) throws {
        let folder = wineMetalGLFolder(in: libraryFolder)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// The release archive holds one top-level folder (`winemetalgl-<version>-x86_64`) with the
    /// module inside it.
    static func findWineMetalGLPackageRoot(in directory: URL) -> URL? {
        if isWineMetalGLModule(directory.appending(path: "module")) { return directory }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        return children.first { isWineMetalGLModule($0.appending(path: "module")) }
    }

    static func isWineMetalGLModule(_ root: URL) -> Bool {
        let required = [
            "x86_64-unix/winemetalgl.so",
            "x86_64-unix/libwinemetalgl.dylib",
            "x86_64-windows/opengl32.dll",
            "x86_64-windows/winemetalgl.dll"
        ]
        return required.allSatisfy {
            FileManager.default.fileExists(atPath: root.appending(path: $0).path)
        }
    }
}

// MARK: - Engine compatibility

extension RumWineInstaller {
    /// Whether a bottle on `engine` can use `renderer`. WineMetalGL needs an x86_64 Wine 11 or
    /// later, which covers Gcenx 11.x builds and CrossOver 26; Wine 10 engines (Sikarugir 10.0)
    /// cannot load it.
    public static func openGLRendererAvailability(
        _ renderer: OpenGLRenderer,
        engine: WineEngine?,
        in libraryFolder: URL = libraryFolder
    ) -> OpenGLRendererAvailability {
        switch renderer {
        case .apple:
            return OpenGLRendererAvailability(renderer: renderer, isAvailable: true)
        case .wineMetalGL:
            guard let engine else {
                return OpenGLRendererAvailability(
                    renderer: renderer, isAvailable: false,
                    reason: String(localized: "No Wine engine is installed.", bundle: .rumKit,
                        comment: "Why WineMetalGL can’t be used")
                )
            }
            let engineName = engine.displayName
            guard let major = wineMajorVersion(of: engine) else {
                return OpenGLRendererAvailability(
                    renderer: renderer,
                    isAvailable: false,
                    reason: String(localized: "\(engineName) is not an x86_64 Wine that WineMetalGL can load into.",
                        bundle: .rumKit, comment: "Why WineMetalGL can’t be used; the value is a Wine engine")
                )
            }
            guard major >= wineMetalGLMinimumWineMajorVersion else {
                return OpenGLRendererAvailability(
                    renderer: renderer,
                    isAvailable: false,
                    reason: String(localized: """
                        Needs a Wine 11 engine; \(engineName) is Wine \(major). Choose a Wine 11 engine in \
                        Configuration → Runtime.
                        """, bundle: .rumKit, comment: "Why WineMetalGL can’t be used: a Wine engine and its version")
                )
            }
            return OpenGLRendererAvailability(renderer: renderer, isAvailable: true)
        }
    }

    /// The Wine major version of an engine, read from the `wine-<version>` build string in its
    /// x86_64 ntdll. Engine names and version labels vary by vendor; the build string does not.
    static func wineMajorVersion(of engine: WineEngine) -> Int? {
        let ntdll = engine.wineURL.appending(path: "lib/wine/x86_64-unix/ntdll.so")
        let key = ntdll.path
        let modified = (try? FileManager.default.attributesOfItem(atPath: key)[.modificationDate]) as? Date
        if let cached = wineVersionCache.value(for: key, modified: modified) {
            return cached
        }
        let major = (try? Data(contentsOf: ntdll, options: .mappedIfSafe)).flatMap(wineMajorVersion(inBuild:))
        wineVersionCache.store(major, for: key, modified: modified)
        return major
    }

    /// Finds `wine-<major>.` in a Wine binary and returns `<major>`.
    static func wineMajorVersion(inBuild data: Data) -> Int? {
        let marker = Data("wine-".utf8)
        var searchStart = data.startIndex
        while let range = data.range(of: marker, in: searchStart..<data.endIndex) {
            var index = range.upperBound
            var digits = ""
            while index < data.endIndex, (0x30...0x39).contains(data[index]), digits.count < 3 {
                digits.append(Character(UnicodeScalar(data[index])))
                index += 1
            }
            if !digits.isEmpty, index < data.endIndex, data[index] == UInt8(ascii: "."),
               let major = Int(digits) {
                return major
            }
            searchStart = range.upperBound
        }
        return nil
    }
}

/// Engines are scanned from the UI on every settings refresh; a Wine tree only changes when it
/// is reinstalled, which moves the file's modification date.
final class WineVersionCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (modified: Date?, major: Int?)] = [:]

    func value(for key: String, modified: Date?) -> Int?? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key], entry.modified == modified, modified != nil else { return nil }
        return .some(entry.major)
    }

    func store(_ major: Int?, for key: String, modified: Date?) {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = (modified, major)
    }
}

extension RumWineInstaller {
    static let wineVersionCache = WineVersionCache()
}
