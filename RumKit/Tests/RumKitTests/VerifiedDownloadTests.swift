//
//  VerifiedDownloadTests.swift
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

import XCTest
@testable import RumKit

final class VerifiedDownloadTests: XCTestCase {
    // SHA-256 of "hello\n".
    private let helloSHA256 = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
    private var file: URL!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory.appending(path: "Rum-VerifiedDownload-\(UUID().uuidString)")
        try Data("hello\n".utf8).write(to: file)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: file)
    }

    private func response(status: Int) -> HTTPURLResponse? {
        HTTPURLResponse(url: URL(filePath: "/a.tar.xz"), statusCode: status, httpVersion: nil, headerFields: nil)
    }

    func testDigestParsing() {
        XCTAssertEqual(RumWineInstaller.sha256(fromDigest: "sha256:\(helloSHA256)"), helloSHA256)
        XCTAssertEqual(RumWineInstaller.sha256(fromDigest: "SHA256:\(helloSHA256.uppercased())"), helloSHA256)
        XCTAssertNil(RumWineInstaller.sha256(fromDigest: nil))
        XCTAssertNil(RumWineInstaller.sha256(fromDigest: "md5:\(helloSHA256)"))
        XCTAssertNil(RumWineInstaller.sha256(fromDigest: "sha256:abc"))
        XCTAssertNil(RumWineInstaller.sha256(fromDigest: "sha256:" + String(repeating: "z", count: 64)))
        XCTAssertNil(RumWineInstaller.sha256(fromDigest: helloSHA256))
    }

    func testAssetDecodesDigestAndToleratesItsAbsence() throws {
        let json = """
        {"tag_name": "11.23", "assets": [
          {"name": "a.tar.xz", "browser_download_url": "https://example.test/a", "size": 1,
           "digest": "sha256:\(helloSHA256)"},
          {"name": "b.tar.xz", "browser_download_url": "https://example.test/b", "size": 2, "digest": null},
          {"name": "c.tar.xz", "browser_download_url": "https://example.test/c", "size": 3}
        ]}
        """
        let release = try JSONDecoder().decode(GcenxRelease.self, from: Data(json.utf8))
        XCTAssertEqual(release.assets.map(\.sha256), [helloSHA256, nil, nil])
    }

    func testReleasesCarryTheAssetChecksum() throws {
        let asset = GcenxAsset(
            name: "wine-staging-11.23-macos-x64.tar.xz",
            browserDownloadUrl: "https://example.test/staging.tar.xz",
            size: 1,
            digest: "sha256:\(helloSHA256)"
        )
        let wine = RumWineInstaller.availableWineReleases(from: [GcenxRelease(tagName: "11.23", assets: [asset])])
        XCTAssertEqual(wine.first?.sha256, helloSHA256)

        let dxmtAsset = GcenxAsset(name: "dxmt-v0.80-builtin.tar.gz", browserDownloadUrl: "https://example.test/d",
                                   size: 1, digest: "sha256:\(helloSHA256)")
        let dxmt = RumWineInstaller.availableDXMTRelease(from: GcenxRelease(tagName: "v0.80", assets: [dxmtAsset]))
        XCTAssertEqual(dxmt?.sha256, helloSHA256)

        let template = GcenxAsset(name: "Template-1.0.11.tar.xz", browserDownloadUrl: "https://example.test/t",
                                  size: 1, digest: nil)
        let templates = RumWineInstaller.availableSikarugirTemplateReleases(
            from: [GcenxRelease(tagName: "v1.0", assets: [template])]
        )
        XCTAssertEqual(templates.count, 1)
        XCTAssertNil(templates.first?.sha256)
    }

    func testMatchingChecksumPasses() throws {
        XCTAssertNoThrow(try RumWineInstaller.verifyDownload(
            at: file, response: response(status: 200), sha256: helloSHA256, name: "a.tar.xz"
        ))
        XCTAssertNoThrow(try RumWineInstaller.verifyDownload(
            at: file, response: response(status: 200), sha256: helloSHA256.uppercased(), name: "a.tar.xz"
        ))
    }

    func testMismatchedChecksumIsRejected() {
        let wrong = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try RumWineInstaller.verifyDownload(
            at: file, response: response(status: 200), sha256: wrong, name: "a.tar.xz"
        )) {
            XCTAssertEqual(
                $0 as? DownloadVerificationError,
                .checksumMismatch(name: "a.tar.xz", expected: wrong, actual: helloSHA256)
            )
        }
    }

    func testMissingChecksumStillPasses() {
        XCTAssertNoThrow(try RumWineInstaller.verifyDownload(
            at: file, response: response(status: 200), sha256: nil, name: "a.tar.xz"
        ))
    }

    func testNonOKStatusIsRejected() {
        XCTAssertThrowsError(try RumWineInstaller.verifyDownload(
            at: file, response: response(status: 404), sha256: nil, name: "a.tar.xz"
        )) {
            XCTAssertEqual($0 as? DownloadVerificationError, .badStatus(name: "a.tar.xz", statusCode: 404))
        }
    }

    func testDownloadVerifiedRejectsMismatchAndRemovesTheFile() async throws {
        let wrong = String(repeating: "0", count: 64)
        do {
            // A file URL goes through URLSession without a network and has no HTTP status.
            let downloaded = try await RumWineInstaller.downloadVerified(from: file, sha256: wrong, name: "a.tar.xz")
            try? FileManager.default.removeItem(at: downloaded)
            XCTFail("Expected a checksum mismatch")
        } catch let error as DownloadVerificationError {
            XCTAssertEqual(error, .checksumMismatch(name: "a.tar.xz", expected: wrong, actual: helloSHA256))
        }

        let downloaded = try await RumWineInstaller.downloadVerified(from: file, sha256: helloSHA256, name: "a.tar.xz")
        defer { try? FileManager.default.removeItem(at: downloaded) }
        XCTAssertEqual(try Data(contentsOf: downloaded), Data("hello\n".utf8))
    }
}
