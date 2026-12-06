//
//  RumWineInstaller+VerifiedDownload.swift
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

import CryptoKit
import Foundation
import os.log

public enum DownloadVerificationError: Error, LocalizedError, Equatable {
    case badStatus(name: String, statusCode: Int)
    case checksumMismatch(name: String, expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .badStatus(let name, let statusCode):
            return String(localized: "Couldn't download \(name): the server answered with HTTP \(statusCode).",
                bundle: .rumKit, comment: "Download error: what was downloaded and an HTTP status code")
        case .checksumMismatch(let name, let expected, let actual):
            return String(localized: """
                The \(name) download is damaged or was changed (expected SHA-256 \(expected), got \(actual)).
                """, bundle: .rumKit, comment: "Download error: what was downloaded and two checksums")
        }
    }
}

/// A release asset Rum downloads from GitHub, with the checksum GitHub publishes for it.
public protocol DownloadableRelease: Sendable {
    var downloadURL: URL { get }
    var assetName: String { get }
    /// Nil when GitHub publishes no digest for the asset.
    var sha256: String? { get }
}

extension WineRelease: DownloadableRelease {}
extension DXMTRelease: DownloadableRelease {}
extension SikarugirTemplateRelease: DownloadableRelease {}

extension GcenxAsset {
    /// The asset's SHA-256 from GitHub's `digest` field. Nil for assets uploaded before GitHub
    /// started publishing digests (mid-2025) or with a digest that isn't a SHA-256.
    public var sha256: String? {
        RumWineInstaller.sha256(fromDigest: digest)
    }

    public var downloadURL: URL? {
        URL(string: browserDownloadUrl)
    }
}

extension RumWineInstaller {
    /// Parses a GitHub asset digest (`sha256:<64 hex digits>`) into a lowercase hex SHA-256.
    static func sha256(fromDigest digest: String?) -> String? {
        guard let digest else { return nil }
        let parts = digest.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "sha256" else { return nil }
        let hex = parts[1].lowercased()
        guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
        return hex
    }

    /// Download a release asset and check it before anything installs it: the server must answer
    /// HTTP 200, and when the release publishes a SHA-256 the file must match it. Assets without
    /// one still download, with a log line saying they couldn't be verified.
    ///
    /// - Returns: The downloaded file, which the caller owns and should remove when done.
    public static func downloadVerified(
        from url: URL,
        sha256: String?,
        name: String,
        session: URLSession = .shared,
        progress: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)? = nil
    ) async throws -> URL {
        let delegate = progress.map(DownloadProgressObserver.init)
        let (file, response) = try await session.download(for: URLRequest(url: url), delegate: delegate)
        do {
            try verifyDownload(at: file, response: response, sha256: sha256, name: name)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return file
    }

    public static func downloadVerified(
        _ release: some DownloadableRelease,
        session: URLSession = .shared,
        progress: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)? = nil
    ) async throws -> URL {
        try await downloadVerified(
            from: release.downloadURL,
            sha256: release.sha256,
            name: release.assetName,
            session: session,
            progress: progress
        )
    }

    /// The checks `downloadVerified` runs on a finished download, separate so they can be tested
    /// without a network.
    static func verifyDownload(
        at file: URL,
        response: URLResponse?,
        sha256 expected: String?,
        name: String
    ) throws {
        // URLSession reports an HTTP error page as a successful download, so check the status.
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw DownloadVerificationError.badStatus(name: name, statusCode: http.statusCode)
        }
        guard let expected = expected?.lowercased() else {
            Logger.wineKit.warning("Downloaded \(name, privacy: .public) without verifying it: no SHA-256 published")
            return
        }
        let actual = try sha256OfFile(at: file)
        guard actual == expected else {
            throw DownloadVerificationError.checksumMismatch(name: name, expected: expected, actual: actual)
        }
    }

    /// SHA-256 of a file as lowercase hex, read in 1 MB chunks so large archives aren't loaded
    /// into memory.
    static func sha256OfFile(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Reports a download's byte counts as they arrive.
private final class DownloadProgressObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let handler: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    init(_ handler: @escaping @Sendable (Int64, Int64) -> Void) {
        self.handler = handler
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let handler = handler
        let observation = task.observe(\.countOfBytesReceived) { task, _ in
            handler(task.countOfBytesReceived, task.countOfBytesExpectedToReceive)
        }
        lock.withLock { self.observation = observation }
    }

    deinit {
        observation?.invalidate()
    }
}
