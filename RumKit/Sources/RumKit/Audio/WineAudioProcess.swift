//
//  WineAudioProcess.swift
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

import CoreAudio
import Darwin
import Foundation

/// A Wine process that Core Audio knows as an audio client. Every Windows program runs as its own
/// macOS process and plays its sound itself, so its bottle and program can be told from the process.
public struct WineAudioProcess: Equatable, Sendable {
    /// Core Audio's object for the process, which a process tap names.
    public let audioObjectID: AudioObjectID
    public let pid: pid_t
    /// The bottle: the process's `WINEPREFIX`.
    public let prefix: URL
    /// The program's file name (`Game.exe`), from the command line Wine shows.
    public let programName: String?

    public init(audioObjectID: AudioObjectID, pid: pid_t, prefix: URL, programName: String?) {
        self.audioObjectID = audioObjectID
        self.pid = pid
        self.prefix = prefix
        self.programName = programName
    }

    /// The Wine processes among Core Audio's clients.
    static func current() -> [WineAudioProcess] {
        CoreAudioObject.system.objectIDs(kAudioHardwarePropertyProcessObjectList).compactMap { objectID in
            let object = CoreAudioObject(id: objectID)
            guard let pid: pid_t = object.value(kAudioProcessPropertyPID),
                  let info = ProcessArguments.read(pid: pid),
                  let prefix = info.environment["WINEPREFIX"], !prefix.isEmpty else { return nil }
            return WineAudioProcess(
                audioObjectID: objectID,
                pid: pid,
                prefix: URL(fileURLWithPath: prefix),
                programName: info.arguments.first.flatMap(Self.programName(fromFirstArgument:))
            )
        }
    }

    /// Wine writes the Windows command line over the process's arguments, so the first one is the
    /// program: usually its full path (`Z:\Games\Game.exe`), sometimes only its name.
    static func programName(fromFirstArgument argument: String) -> String? {
        guard let name = argument.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last,
              name.lowercased().hasSuffix(".exe") else { return nil }
        return String(name)
    }
}

/// A process's arguments and environment, from `KERN_PROCARGS2`. Works for the user's own processes.
struct ProcessArguments {
    let arguments: [String]
    let environment: [String: String]

    static func read(pid: pid_t) -> ProcessArguments? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(Array(buffer.prefix(size)))
    }

    /// The layout: argc, the executable path, padding NULs, argc arguments, then the environment.
    /// Wine rewrites the argument area, so argc can be off; `KEY=value` strings with an
    /// upper-case key count as the environment wherever they are.
    static func parse(_ buffer: [UInt8]) -> ProcessArguments? {
        guard buffer.count > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let strings = buffer.dropFirst(MemoryLayout<Int32>.size)
            .split(separator: 0, omittingEmptySubsequences: true)
            .compactMap { String(bytes: $0, encoding: .utf8) }
        guard !strings.isEmpty else { return nil }
        let rest = strings.dropFirst()  // the executable path
        let arguments = Array(rest.prefix(max(argc, 0)))
        var environment: [String: String] = [:]
        for entry in rest {
            guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { continue }
            let key = entry[..<equals]
            guard key.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }) else { continue }
            environment[String(key)] = String(entry[entry.index(after: equals)...])
        }
        return ProcessArguments(arguments: arguments, environment: environment)
    }
}
