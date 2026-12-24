//
//  Wine+Logging.swift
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

extension Wine {
    public static let logsFolder = FileManager.default.urls(
        for: .libraryDirectory, in: .userDomainMask
    )[0].appending(path: "Logs").appending(path: Bundle.rumDataFolderName)

    public static func makeFileHandle() throws -> FileHandle {
        try makeLogFile().fileHandle
    }

    static func makeLogFile() throws -> (url: URL, fileHandle: FileHandle) {
        if !FileManager.default.fileExists(atPath: Self.logsFolder.path) {
            try FileManager.default.createDirectory(at: Self.logsFolder, withIntermediateDirectories: true)
        }

        let dateString = Date.now.ISO8601Format()
        let fileURL = Self.logsFolder.appending(path: dateString).appendingPathExtension("log")
        try "".write(to: fileURL, atomically: true, encoding: .utf8)
        return try (fileURL, FileHandle(forWritingTo: fileURL))
    }

    /// A log for one launch, starting with how the bottle is set up.
    static func makeProgramLog(
        for bottle: Bottle, backend: GraphicsBackend, directPlay: DirectPlaySupport
    ) throws -> (url: URL, fileHandle: FileHandle) {
        let logFile = try makeLogFile()
        logFile.fileHandle.writeApplicaitonInfo()
        logFile.fileHandle.writeInfo(for: bottle, graphicsBackend: backend)
        logFile.fileHandle.write(line: directPlayInfo(directPlay, bottle: bottle))
        return logFile
    }
}
