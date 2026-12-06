//
//  RendererStateError.swift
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

public enum RendererStateError: Error, LocalizedError, Equatable, Sendable {
    case missingReplacementFile(String)
    case userModifiedFile(String)
    case invalidManifest(String)

    public var errorDescription: String? {
        switch self {
        case .missingReplacementFile(let path):
            return String(localized: "Renderer file is missing: \(path)", bundle: .rumKit,
                comment: "Error; the value is a file path")
        case .userModifiedFile(let path):
            return String(localized: "Renderer file was changed outside Rum and cannot be replaced safely: \(path)",
                bundle: .rumKit, comment: "Error; the value is a file path")
        case .invalidManifest(let path):
            return String(localized: "Renderer state is invalid and cannot be used safely: \(path)", bundle: .rumKit,
                comment: "Error; the value is a file path")
        }
    }
}
