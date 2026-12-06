//
//  SemanticVersion+Extensions.swift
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
import SemanticVersion

public extension SemanticVersion {
    /// SemVer 2.0 precedence, build metadata ignored. SemanticVersion's own `<` compares
    /// pre-release labels as plain text, which puts `beta.10` before `beta.2`.
    func precedes(_ other: SemanticVersion) -> Bool {
        if major != other.major { return major < other.major }
        if minor != other.minor { return minor < other.minor }
        if patch != other.patch { return patch < other.patch }
        // A release comes after all of its pre-releases.
        if preRelease.isEmpty || other.preRelease.isEmpty {
            return !preRelease.isEmpty && other.preRelease.isEmpty
        }
        let lhs = preRelease.split(separator: ".")
        let rhs = other.preRelease.split(separator: ".")
        for (left, right) in zip(lhs, rhs) where left != right {
            switch (Int(left), Int(right)) {
            case let (leftNumber?, rightNumber?): return leftNumber < rightNumber
            case (.some, nil): return true   // Numeric identifiers sort before alphanumeric ones.
            case (nil, .some): return false
            case (nil, nil): return left < right
            }
        }
        return lhs.count < rhs.count
    }

    /// Whether release `candidate` is newer than `current`, both plain version strings without a
    /// `v` prefix. Strings that aren't semantic versions are compared numerically.
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        if let candidateVersion = SemanticVersion(candidate), let currentVersion = SemanticVersion(current) {
            return currentVersion.precedes(candidateVersion)
        }
        return candidate.compare(current, options: .numeric) == .orderedDescending
    }
}
