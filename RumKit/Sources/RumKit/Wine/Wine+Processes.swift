//
//  Wine+Processes.swift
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

/// A Windows process, as `tasklist` lists it.
public struct WineProcess: Equatable, Sendable {
    public let name: String
    public let pid: String

    /// Reads `tasklist`'s table (Wine 11: name, PID, session name and number, memory) and the
    /// `name,PID` lines of older Wines. Anything else Wine prints is skipped.
    public static func parse(tasklist output: String) -> [WineProcess] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            if let match = line.firstMatch(of: /^(.+?)\s+(\d+)\s+\S+\s+\d+\s+[\d.,]+\sK\s*$/) {
                return WineProcess(name: String(match.1), pid: String(match.2))
            }
            if let match = line.firstMatch(of: /^([^,]+),(\d+)\s*$/) {
                return WineProcess(name: String(match.1), pid: String(match.2))
            }
            return nil
        }
    }

    /// Processes Wine runs by itself in every bottle.
    static let systemNames: Set<String> = [
        "conhost.exe", "explorer.exe", "plugplay.exe", "rpcss.exe", "services.exe", "start.exe", "svchost.exe",
        "tasklist.exe", "winedevice.exe", "wineboot.exe", "winemenubuilder.exe", "lsass.exe"
    ]
}

extension Wine {
    /// The processes running in a bottle.
    public static func processes(in bottle: Bottle) async throws -> [WineProcess] {
        WineProcess.parse(tasklist: try await runWine(["tasklist.exe"], bottle: bottle))
    }
}
