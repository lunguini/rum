//
//  BottleSettings.swift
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

public struct PinnedProgram: Codable, Hashable, Equatable {
    public var name: String
    public var url: URL?
    public var removable: Bool
    /// When it was added to the Library, for Home's Recently Added. Nil for pins from before
    /// this was tracked.
    public var added: Date?

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
        self.added = Date()
        do {
            let volume = try url.resourceValues(forKeys: [.volumeURLKey]).volume
            self.removable = try !(volume?.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal ?? false)
        } catch {
            self.removable = false
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.url = try container.decodeIfPresent(URL.self, forKey: .url)
        self.removable = try container.decodeIfPresent(Bool.self, forKey: .removable) ?? false
        self.added = try container.decodeIfPresent(Date.self, forKey: .added)
    }
}

public struct RunHistoryEntry: Codable, Hashable, Equatable {
    public var name: String
    public var url: URL
    public var lastRun: Date
    /// How many times the program was started from Rum. Entries from before this was tracked
    /// count as one.
    public var runCount: Int
    /// Total time at least one instance was running, in seconds.
    public var playTime: TimeInterval
    /// When the program was started, for the last `runDatesKept` (older ones are dropped).
    /// Entries from before this was tracked start with their last run.
    public var runDates: [Date]

    /// How far back `runDates` goes.
    public static let runDatesKept: TimeInterval = 90 * 24 * 60 * 60

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
        self.lastRun = Date()
        self.runCount = 1
        self.playTime = 0
        self.runDates = [lastRun]
    }

    /// Records a run at `date`, forgetting runs older than `runDatesKept`.
    public mutating func recordRun(at date: Date = Date()) {
        lastRun = date
        runCount += 1
        runDates.append(date)
        let cutoff = date.addingTimeInterval(-Self.runDatesKept)
        runDates.removeAll { $0 < cutoff }
    }

    /// Number of runs since `date`. Only reliable within `runDatesKept`.
    public func runCount(since date: Date) -> Int {
        runDates.count { $0 >= date }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.url = try container.decode(URL.self, forKey: .url)
        self.lastRun = try container.decode(Date.self, forKey: .lastRun)
        self.runCount = try container.decodeIfPresent(Int.self, forKey: .runCount) ?? 1
        self.playTime = try container.decodeIfPresent(TimeInterval.self, forKey: .playTime) ?? 0
        self.runDates = try container.decodeIfPresent([Date].self, forKey: .runDates) ?? [lastRun]
    }
}

public struct BottleInfo: Codable, Equatable {
    var name: String = "Bottle"
    var pins: [PinnedProgram] = []
    var blocklist: [URL] = []
    var runHistory: [RunHistoryEntry] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Bottle"
        self.pins = try container.decodeIfPresent([PinnedProgram].self, forKey: .pins) ?? []
        self.blocklist = try container.decodeIfPresent([URL].self, forKey: .blocklist) ?? []
        self.runHistory = try container.decodeIfPresent([RunHistoryEntry].self, forKey: .runHistory) ?? []
    }
}

public enum WinVersion: String, CaseIterable, Codable, Sendable {
    case winXP = "winxp64"
    case win7 = "win7"
    case win8 = "win8"
    case win81 = "win81"
    case win10 = "win10"
    case win11 = "win11"

    public func pretty() -> String {
        switch self {
        case .winXP:
            return "Windows XP"
        case .win7:
            return "Windows 7"
        case .win8:
            return "Windows 8"
        case .win81:
            return "Windows 8.1"
        case .win10:
            return "Windows 10"
        case .win11:
            return "Windows 11"
        }
    }
}

public enum EnhancedSync: Codable, Equatable {
    case none, esync, msync
}

public enum BottleArchitecture: String, CaseIterable, Codable, Equatable, Sendable {
    case win64
    case win32

    public func pretty() -> String {
        switch self {
        case .win64:
            return String(localized: "64-bit", bundle: .rumKit, comment: "A bottle or program architecture")
        case .win32:
            return String(localized: "32-bit legacy", bundle: .rumKit, comment: "A bottle or program architecture")
        }
    }
}

public struct BottleWineConfig: Codable, Equatable {
    static let defaultWineVersion = SemanticVersion(11, 6, 0)
    var wineVersion: SemanticVersion = Self.defaultWineVersion
    var windowsVersion: WinVersion = .win10
    var architecture: BottleArchitecture = .win64
    var enhancedSync: EnhancedSync = .msync
    var avxEnabled: Bool = false

    public init() {}

    // swiftlint:disable line_length
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.wineVersion = try container.decodeIfPresent(SemanticVersion.self, forKey: .wineVersion) ?? Self.defaultWineVersion
        self.windowsVersion = try container.decodeIfPresent(WinVersion.self, forKey: .windowsVersion) ?? .win10
        self.architecture = try container.decodeIfPresent(BottleArchitecture.self, forKey: .architecture) ?? .win64
        self.enhancedSync = try container.decodeIfPresent(EnhancedSync.self, forKey: .enhancedSync) ?? .msync
        self.avxEnabled = try container.decodeIfPresent(Bool.self, forKey: .avxEnabled) ?? false
    }
    // swiftlint:enable line_length
}

public struct BottleMetalConfig: Codable, Equatable {
    var metalHud: Bool = false
    var metalTrace: Bool = false
    var dxrEnabled: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.metalHud = try container.decodeIfPresent(Bool.self, forKey: .metalHud) ?? false
        self.metalTrace = try container.decodeIfPresent(Bool.self, forKey: .metalTrace) ?? false
        self.dxrEnabled = try container.decodeIfPresent(Bool.self, forKey: .dxrEnabled) ?? false
    }
}

public enum DXVKHUD: Codable, Equatable {
    case full, partial, fps, off
}

public struct BottleDXVKConfig: Codable, Equatable {
    var dxvk: Bool = true
    var dxvkAsync: Bool = true
    var dxvkHud: DXVKHUD = .off
    /// Frame rate cap applied via `DXVK_FRAME_RATE`. `0` means unlimited.
    var dxvkFrameRate: Int = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.dxvk = try container.decodeIfPresent(Bool.self, forKey: .dxvk) ?? true
        self.dxvkAsync = try container.decodeIfPresent(Bool.self, forKey: .dxvkAsync) ?? true
        self.dxvkHud = try container.decodeIfPresent(DXVKHUD.self, forKey: .dxvkHud) ?? .off
        self.dxvkFrameRate = try container.decodeIfPresent(Int.self, forKey: .dxvkFrameRate) ?? 0
    }
}

public struct BottleSettings: Codable, Equatable {
    static let defaultFileVersion = SemanticVersion(1, 0, 0)

    var fileVersion: SemanticVersion = Self.defaultFileVersion
    private var info: BottleInfo
    private var wineConfig: BottleWineConfig
    private var metalConfig: BottleMetalConfig
    var dxvkConfig: BottleDXVKConfig
    /// New renderer selection. `nil` means this is an older metadata file and the legacy `dxvk`
    /// Boolean below is the source of truth until the bottle is explicitly migrated or edited.
    var selectedGraphicsBackend: GraphicsBackend?
    /// OpenGL renderer. `nil` (bottles from before this setting) means Apple OpenGL.
    var selectedOpenGLRenderer: OpenGLRenderer?
    /// Optional engine pin. `nil` means the bottle follows Rum's global Wine default.
    public var wineEngineID: String?
    /// Volume (0–1) of everything the bottle plays, applied live. `nil` is full volume.
    public var volume: Double?

    public init() {
        self.info = BottleInfo()
        self.wineConfig = BottleWineConfig()
        self.metalConfig = BottleMetalConfig()
        self.dxvkConfig = BottleDXVKConfig()
        self.selectedGraphicsBackend = nil
        self.selectedOpenGLRenderer = nil
        self.wineEngineID = nil
        self.volume = nil
    }

    // swiftlint:disable line_length
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.fileVersion = try container.decodeIfPresent(SemanticVersion.self, forKey: .fileVersion) ?? Self.defaultFileVersion
        self.info = try container.decodeIfPresent(BottleInfo.self, forKey: .info) ?? BottleInfo()
        self.wineConfig = try container.decodeIfPresent(BottleWineConfig.self, forKey: .wineConfig) ?? BottleWineConfig()
        self.metalConfig = try container.decodeIfPresent(BottleMetalConfig.self, forKey: .metalConfig) ?? BottleMetalConfig()
        self.dxvkConfig = try container.decodeIfPresent(BottleDXVKConfig.self, forKey: .dxvkConfig) ?? BottleDXVKConfig()
        self.selectedGraphicsBackend = try container.decodeIfPresent(
            GraphicsBackend.self, forKey: .selectedGraphicsBackend
        )
        self.selectedOpenGLRenderer = try container.decodeIfPresent(
            OpenGLRenderer.self, forKey: .selectedOpenGLRenderer
        )
        self.wineEngineID = try container.decodeIfPresent(String.self, forKey: .wineEngineID)
        self.volume = try container.decodeIfPresent(Double.self, forKey: .volume)
    }
    // swiftlint:enable line_length

    /// The name of this bottle
    public var name: String {
        get { return info.name }
        set { info.name = newValue }
    }

    /// The version of wine used by this bottle
    public var wineVersion: SemanticVersion {
        get { return wineConfig.wineVersion }
        set { wineConfig.wineVersion = newValue }
    }

    /// The version of windows used by this bottle
    public var windowsVersion: WinVersion {
        get { return wineConfig.windowsVersion }
        set { wineConfig.windowsVersion = newValue }
    }

    /// The Wine prefix architecture selected when this bottle is created.
    public var architecture: BottleArchitecture {
        get { return wineConfig.architecture }
        set { wineConfig.architecture = newValue }
    }

    public var avxEnabled: Bool {
        get { return wineConfig.avxEnabled }
        set { wineConfig.avxEnabled = newValue }
    }

    /// The pinned programs on this bottle
    public var pins: [PinnedProgram] {
        get { return info.pins }
        set { info.pins = newValue }
    }

    /// The blocked applicaitons on this bottle
    public var blocklist: [URL] {
        get { return info.blocklist }
        set { info.blocklist = newValue }
    }

    /// The run history for this bottle
    public var runHistory: [RunHistoryEntry] {
        get { return info.runHistory }
        set { info.runHistory = newValue }
    }

    public var enhancedSync: EnhancedSync {
        get { return wineConfig.enhancedSync }
        set { wineConfig.enhancedSync = newValue }
    }

    public var metalHud: Bool {
        get { return metalConfig.metalHud }
        set { metalConfig.metalHud = newValue }
    }

    public var metalTrace: Bool {
        get { return metalConfig.metalTrace }
        set { metalConfig.metalTrace = newValue }
    }

    public var dxrEnabled: Bool {
        get { return metalConfig.dxrEnabled }
        set { metalConfig.dxrEnabled = newValue }
    }

    @discardableResult
    public static func decode(from metadataURL: URL) throws -> BottleSettings {
        guard FileManager.default.fileExists(atPath: metadataURL.path(percentEncoded: false)) else {
            var settings = BottleSettings()
            // Write the explicit default so a newly created bottle has the same schema as a
            // migrated bottle while retaining the legacy `dxvk` field for older Rum versions.
            settings.selectedGraphicsBackend = .dxvk
            try settings.encode(to: metadataURL)
            return settings
        }

        let decoder = PropertyListDecoder()
        let data = try Data(contentsOf: metadataURL)
        var settings = try decoder.decode(BottleSettings.self, from: data)

        // Never replace a file from another version with defaults: that would wipe the bottle's
        // settings. The caller decides what to do (see `Bottle.init`).
        guard settings.fileVersion == BottleSettings.defaultFileVersion else {
            throw BottleSettingsError.unsupportedFileVersion(settings.fileVersion)
        }

        if settings.selectedGraphicsBackend == nil {
            settings.selectedGraphicsBackend = settings.dxvkConfig.dxvk ? .dxvk : .wineD3D
            try settings.encode(to: metadataURL)
        }

        return settings
    }

    func encode(to metadataUrl: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let data = try encoder.encode(self)
        try data.write(to: metadataUrl, options: .atomic)
    }

}

public enum BottleSettingsError: Error, LocalizedError {
    case unsupportedFileVersion(SemanticVersion)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFileVersion(let version):
            let versionText = version.description
            return String(localized: "The bottle's settings are from an unsupported version (\(versionText)).",
                bundle: .rumKit, comment: "Error; the value is a version number")
        }
    }
}
