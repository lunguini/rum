//
//  BundleIdentifierTests.swift
//  RumKitTests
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

final class BundleIdentifierTests: XCTestCase {
    private var library: URL!

    override func setUpWithError() throws {
        library = FileManager.default.temporaryDirectory.appending(path: "BundleIdentifierTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: library)
    }

    func testLegacyIdentifierKeepsProfileSuffix() {
        XCTAssertEqual(Bundle.legacyIdentifier(for: "com.lunguini.rum"), "com.adrianlungu.rum")
        XCTAssertEqual(
            Bundle.legacyIdentifier(for: "com.lunguini.rum.profile.fresh"),
            "com.adrianlungu.rum.profile.fresh"
        )
        XCTAssertNil(Bundle.legacyIdentifier(for: "com.lunguini.rumble"))
        XCTAssertNil(Bundle.legacyIdentifier(for: "com.apple.dt.xctest.tool"))
    }

    func testExistingInstallKeepsItsDataFolder() throws {
        try FileManager.default.createDirectory(
            at: library.appending(path: "Containers/com.adrianlungu.rum/Bottles"),
            withIntermediateDirectories: true
        )
        XCTAssertEqual(Bundle.dataFolderName(for: "com.lunguini.rum", library: library), "com.adrianlungu.rum")
    }

    func testNewInstallUsesNewIdentifier() {
        XCTAssertEqual(Bundle.dataFolderName(for: "com.lunguini.rum", library: library), "com.lunguini.rum")
    }

    func testOtherIdentifiersAreLeftAlone() throws {
        try FileManager.default.createDirectory(
            at: library.appending(path: "Application Support/com.adrianlungu.rum"),
            withIntermediateDirectories: true
        )
        // The test runner must never be pointed at someone's real Rum data.
        XCTAssertEqual(
            Bundle.dataFolderName(for: "com.apple.dt.xctest.tool", library: library),
            "com.apple.dt.xctest.tool"
        )
    }

    func testRumKitResourcesAreFound() {
        // Falling back to the main bundle would silently drop every translation.
        XCTAssertEqual(Bundle.rumKit.bundleURL.lastPathComponent, "RumKit_RumKit.bundle")
        XCTAssertNotNil(Bundle.rumKit.url(forResource: "Localizable", withExtension: "strings")
            ?? Bundle.rumKit.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.rumKit.urls(forResourcesWithExtension: "strings", subdirectory: nil)?.first
            ?? Bundle.rumKit.urls(forResourcesWithExtension: "lproj", subdirectory: nil)?.first)
    }

    func testOnlyTheTestRunnerCanBorrowRumsData() {
        let rum = "com.lunguini.rum", runner = "com.apple.dt.xctest.tool"
        XCTAssertEqual(Bundle.dataIdentifier(for: runner, override: rum), rum)
        XCTAssertEqual(Bundle.dataIdentifier(for: runner, override: nil), runner)
        XCTAssertEqual(Bundle.dataIdentifier(for: rum, override: "com.example.other"), rum)
    }
}
