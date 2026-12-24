//
//  RumWineInstaller+DirectPlay.swift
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

/// Microsoft's DirectPlay, which older games use for multiplayer. Wine's own can join sessions but
/// not host them ("session creation is not yet supported"), and games tend to quit when it fails.
///
/// The files can't ship with Rum, so they come from Microsoft's February 2010 DirectX package, the
/// one winetricks' `directplay` uses. Microsoft no longer hosts it, hence the mirror; the package
/// and every file taken from it are checked against pinned checksums.
enum DirectPlayRuntime {
    static let packageName = "directx_feb2010_redist.exe"
    static let packageSHA256 = "f6d191e89a963d7cca34f169d30f49eab99c1ed3bb92da73ec43617caaa1e93f"
    static let packageURL = URL(string: "https://files.holarse-linuxgaming.de/mirrors/microsoft/\(packageName)")
    /// The cabinet inside the package that holds DirectPlay.
    static let cabinetName = "dxnt.cab"

    /// DirectPlay 1–7 and the TCP/IP and NAT helpers it loads. DirectPlay 8 (`dpnet`) is a
    /// different API and stays Wine's.
    static let files = [
        "dplaysvr.exe": "e3ee1e2d903237131ba42c770f07e7eceaa3574b4ce718062a4e3c1f9cdbf893",
        "dplayx.dll": "f50362966d69446f3f562946e77cb72ba8058abcddfadac4d2b0841e07434c3c",
        "dpmodemx.dll": "200753c96fd4ceac9b9bbed12a4b74d5c25df522cb32820dfc58d3d193be8eec",
        "dpnhpast.dll": "ab9743ce54837735f0e1cb8840ac58d578093078bc80e0dd91219dc37e5a703d",
        "dpnhupnp.dll": "59e74dd3de40e22aac95133cf746be32cb0de40e4fc801cf63be13d9e2ca8134",
        "dpwsockx.dll": "0725598871b2f1f65ccd0235683873346c8024a38dead045bce20526af65654d"
    ]
}

extension RumWineInstaller {
    static func directPlayFolder(in libraryFolder: URL = libraryFolder) -> URL {
        libraryFolder.appending(path: "DirectPlay")
    }

    static func isDirectPlayInstalled(in libraryFolder: URL = libraryFolder) -> Bool {
        let folder = directPlayFolder(in: libraryFolder)
        return DirectPlayRuntime.files.keys.allSatisfy {
            FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
        }
    }

    static func downloadAndInstallDirectPlay(
        in libraryFolder: URL = libraryFolder,
        progress: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)? = nil
    ) async throws {
        guard let url = DirectPlayRuntime.packageURL else { throw URLError(.badURL) }
        let package = try await downloadVerified(
            from: url, sha256: DirectPlayRuntime.packageSHA256, name: DirectPlayRuntime.packageName, progress: progress
        )
        defer { try? FileManager.default.removeItem(at: package) }
        try installDirectPlay(fromPackage: package, in: libraryFolder)
    }

    /// Unpack a DirectX package. macOS's `tar` reads both the self-extracting package and the
    /// cabinet inside it.
    static func installDirectPlay(fromPackage package: URL, in libraryFolder: URL) throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: "Rum-DirectPlay-\(UUID().uuidString)")
        let unpacked = temporary.appending(path: "DirectPlay")
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        try Tar.extract([DirectPlayRuntime.cabinetName], from: package, to: temporary)
        try Tar.extract(
            DirectPlayRuntime.files.keys.sorted(),
            from: temporary.appending(path: DirectPlayRuntime.cabinetName),
            to: unpacked
        )
        try installDirectPlay(fromFolder: unpacked, checksums: DirectPlayRuntime.files, in: libraryFolder)
    }

    static func installDirectPlay(
        fromFolder folder: URL, checksums: [String: String], in libraryFolder: URL
    ) throws {
        for (name, expected) in checksums {
            let actual = try sha256OfFile(at: folder.appending(path: name))
            guard actual == expected else {
                throw DownloadVerificationError.checksumMismatch(name: name, expected: expected, actual: actual)
            }
        }
        let destination = directPlayFolder(in: libraryFolder)
        try FileManager.default.createDirectory(at: libraryFolder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: folder, to: destination)
    }
}

/// Downloads DirectPlay once, however many games ask for it at the same time.
actor DirectPlayDownloader {
    static let shared = DirectPlayDownloader()
    private var download: Task<Void, Error>?

    func install(progress: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)?) async throws {
        if RumWineInstaller.isDirectPlayInstalled() { return }
        if let download { return try await download.value }
        let task = Task { try await RumWineInstaller.downloadAndInstallDirectPlay(progress: progress) }
        download = task
        defer { download = nil }
        try await task.value
    }
}
