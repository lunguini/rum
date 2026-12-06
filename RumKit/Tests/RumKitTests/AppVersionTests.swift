//
//  AppVersionTests.swift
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

import SemanticVersion
import XCTest
@testable import RumKit

final class AppVersionTests: XCTestCase {
    func testPreReleaseOrdering() {
        let ordered = [
            "1.9.9", "2.0.0-alpha.1", "2.0.0-alpha.beta", "2.0.0-beta", "2.0.0-beta.2",
            "2.0.0-beta.3", "2.0.0-beta.10", "2.0.0-rc.1", "2.0.0", "2.0.1", "2.0.10", "2.1.0"
        ]
        for (index, older) in ordered.enumerated() {
            for newer in ordered[(index + 1)...] {
                XCTAssertTrue(SemanticVersion.isVersion(newer, newerThan: older), "\(newer) > \(older)")
                XCTAssertFalse(SemanticVersion.isVersion(older, newerThan: newer), "\(older) < \(newer)")
            }
            XCTAssertFalse(SemanticVersion.isVersion(older, newerThan: older), "\(older) == \(older)")
        }
    }

    func testBetaUsersHearOfNewBetas() {
        XCTAssertTrue(SemanticVersion.isVersion("2.0.0-beta.4", newerThan: "2.0.0-beta.3"))
        XCTAssertFalse(SemanticVersion.isVersion("2.0.0-beta.3", newerThan: "2.0.0"))
    }

    func testNonSemanticVersionsFallBackToNumericComparison() {
        XCTAssertTrue(SemanticVersion.isVersion("2.1", newerThan: "2.0.9"))
        XCTAssertFalse(SemanticVersion.isVersion("2.0", newerThan: "2.0.9"))
    }

    func testFullVersionComesFromRumFullVersion() {
        XCTAssertEqual(
            Bundle.rumVersion(from: ["RumFullVersion": "2.0.0-beta.3", "CFBundleShortVersionString": "2.0.0"]),
            "2.0.0-beta.3"
        )
        // Unset or unexpanded build settings fall back to the short version.
        XCTAssertEqual(
            Bundle.rumVersion(from: ["RumFullVersion": "$(RUM_FULL_VERSION)", "CFBundleShortVersionString": "2.0.0"]),
            "2.0.0"
        )
        XCTAssertEqual(Bundle.rumVersion(from: ["RumFullVersion": "", "CFBundleShortVersionString": "2.0.0"]), "2.0.0")
        XCTAssertEqual(Bundle.rumVersion(from: nil), "")
    }
}
