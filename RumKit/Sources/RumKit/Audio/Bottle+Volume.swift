//
//  Bottle+Volume.swift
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

public extension Bottle {
    /// Whether `process` runs in this bottle. A URL made from an existing folder's path ends in
    /// "/" and the bottle's doesn't, so the paths are compared without it.
    func contains(_ process: WineAudioProcess) -> Bool {
        func folder(_ url: URL) -> String {
            var path = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            return path
        }
        return folder(url) == folder(process.prefix)
    }

    /// The volume `process` plays at: the bottle's, times its program's when it has one.
    func volume(for process: WineAudioProcess) -> Float {
        let bottleVolume = settings.volume ?? 1
        let programVolume = process.programName.flatMap(savedVolume(ofProgramNamed:)) ?? 1
        return Float(bottleVolume * programVolume)
    }

    /// Read from the program's settings file, which is named after the program and written as a
    /// slider moves. `programs` won't do: it's empty until the bottle is opened, and programs can
    /// live outside the bottle.
    private func savedVolume(ofProgramNamed name: String) -> Double? {
        let file = url.appending(path: "Program Settings").appending(path: name).appendingPathExtension("plist")
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListDecoder().decode(ProgramSettings.self, from: data).volume
    }
}

public extension Array where Element == Bottle {
    /// The volume `process` plays at, from the bottle it runs in; full volume for other processes.
    func volume(for process: WineAudioProcess) -> Float {
        first { $0.contains(process) }?.volume(for: process) ?? 1
    }
}
