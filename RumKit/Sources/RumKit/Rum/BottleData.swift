//
//  BottleData.swift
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
import os.log

public struct BottleData: Codable {
    public static let containerDir = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library")
        .appending(path: "Containers")
        .appending(path: Bundle.rumDataFolderName)

    public static let bottleEntriesDir = containerDir
        .appending(path: "BottleVM")
        .appendingPathExtension("plist")

    public static let defaultBottleDir = containerDir
        .appending(path: "Bottles")

    static let currentVersion = SemanticVersion(1, 0, 0)

    private var fileVersion: SemanticVersion
    public var paths: [URL] = [] {
        didSet {
            encode()
        }
    }
    /// Where the list is stored. Not part of the file.
    private var fileURL: URL = BottleData.bottleEntriesDir
    /// False when an unreadable list could not be moved aside, so writing would destroy it.
    private var canWrite = true

    private enum CodingKeys: String, CodingKey {
        case fileVersion, paths
    }

    public init() {
        self.init(fileURL: Self.bottleEntriesDir)
    }

    /// Loads the list at `fileURL`. A missing file starts an empty list. A file that can't be read
    /// (corrupt, another version) is moved aside to a timestamped `.bak` and the list starts
    /// empty in memory; nothing is written until the list changes.
    init(fileURL: URL) {
        fileVersion = Self.currentVersion
        self.fileURL = fileURL

        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            encode()
            return
        }

        do {
            try decode()
        } catch {
            let path = fileURL.path(percentEncoded: false)
            Logger.wineKit.error("Could not read the bottle list `\(path)`: \(error)")
            do {
                let backup = try FileManager.default.backUpUnreadableFile(at: fileURL, move: true)
                Logger.wineKit.error("Moved the unreadable bottle list to `\(backup.path(percentEncoded: false))`")
            } catch {
                Logger.wineKit.error("Could not move the unreadable bottle list aside, so it won't be saved: \(error)")
                canWrite = false
            }
        }
    }

    public mutating func loadBottles() -> [Bottle] {
        var bottles: [Bottle] = []

        for path in paths {
            let bottleMetadata = path
                .appending(path: "Metadata")
                .appendingPathExtension("plist")
                .path(percentEncoded: false)

            if FileManager.default.fileExists(atPath: bottleMetadata) {
                bottles.append(Bottle(bottleUrl: path, isAvailable: true))
            } else {
                bottles.append(Bottle(bottleUrl: path))
            }
        }

        return bottles
    }

    private mutating func decode() throws {
        let data = try Data(contentsOf: fileURL)
        let decoded = try PropertyListDecoder().decode(BottleData.self, from: data)
        guard decoded.fileVersion == Self.currentVersion else {
            throw BottleDataError.unsupportedFileVersion(decoded.fileVersion)
        }
        // Assigning `self` doesn't fire `paths.didSet`, so nothing is written back.
        let fileURL = self.fileURL
        self = decoded
        self.fileURL = fileURL
    }

    @discardableResult
    private func encode() -> Bool {
        guard canWrite else { return false }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml

        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try encoder.encode(self)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            Logger.wineKit.error("Could not save the bottle list: \(error)")
            return false
        }
    }
}

enum BottleDataError: Error {
    case unsupportedFileVersion(SemanticVersion)
}
