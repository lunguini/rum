//
//  SettingsDataLossTests.swift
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

/// A bottle list or bottle settings file Rum can't read must never be replaced by defaults.
final class SettingsDataLossTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "rum-dataloss-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func backups(of url: URL) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(url.lastPathComponent + ".") && $0.pathExtension == "bak" }
    }

    /// Rewrites the plist at `url` with a newer `fileVersion` major and returns its bytes.
    private func withFutureFileVersion(_ url: URL) throws -> Data {
        var plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        )
        var version = try XCTUnwrap(plist["fileVersion"] as? [String: Any])
        version["major"] = 9
        plist["fileVersion"] = version
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
        return data
    }

    // MARK: - Bottle list

    func testBottleListRoundTrips() {
        let listURL = root.appending(path: "BottleVM.plist")
        var list = BottleData(fileURL: listURL)
        list.paths = [root.appending(path: "One")]
        XCTAssertEqual(BottleData(fileURL: listURL).paths, [root.appending(path: "One")])
    }

    func testCorruptBottleListIsMovedAsideNotWiped() throws {
        let listURL = root.appending(path: "BottleVM.plist")
        let corrupt = Data("not a plist".utf8)
        try corrupt.write(to: listURL)

        var list = BottleData(fileURL: listURL)
        XCTAssertEqual(list.paths, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: listURL.path(percentEncoded: false)),
                       "Nothing is written until the list changes")
        let backup = try XCTUnwrap(try backups(of: listURL).first)
        XCTAssertEqual(try Data(contentsOf: backup), corrupt)

        list.paths = [root.appending(path: "New")]
        XCTAssertEqual(BottleData(fileURL: listURL).paths, [root.appending(path: "New")])
        XCTAssertEqual(try Data(contentsOf: backup), corrupt)
    }

    func testBottleListFromAnotherVersionIsKept() throws {
        let listURL = root.appending(path: "BottleVM.plist")
        _ = BottleData(fileURL: listURL)
        let original = try withFutureFileVersion(listURL)

        _ = BottleData(fileURL: listURL)
        let backup = try XCTUnwrap(try backups(of: listURL).first)
        XCTAssertEqual(try Data(contentsOf: backup), original)
    }

    // MARK: - Bottle settings

    func testCorruptBottleSettingsAreBackedUpAndNeverOverwritten() throws {
        let bottleURL = root.appending(path: "Bottle")
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)
        let metadata = bottleURL.appending(path: "Metadata.plist")
        let corrupt = Data("garbage".utf8)
        try corrupt.write(to: metadata)

        let bottle = Bottle(bottleUrl: bottleURL, isAvailable: true)
        XCTAssertFalse(bottle.isAvailable)
        bottle.settings.name = "Changed"
        XCTAssertEqual(try Data(contentsOf: metadata), corrupt)
        XCTAssertEqual(try backups(of: metadata).count, 1)

        // Loading again doesn't pile up identical backups.
        _ = Bottle(bottleUrl: bottleURL, isAvailable: true)
        XCTAssertEqual(try backups(of: metadata).count, 1)
    }

    func testBottleSettingsFromAnotherVersionThrowInsteadOfResetting() throws {
        let metadata = root.appending(path: "Metadata.plist")
        var settings = BottleSettings()
        settings.name = "Mine"
        try settings.encode(to: metadata)
        let original = try withFutureFileVersion(metadata)

        XCTAssertThrowsError(try BottleSettings.decode(from: metadata))
        XCTAssertEqual(try Data(contentsOf: metadata), original)
    }
}
