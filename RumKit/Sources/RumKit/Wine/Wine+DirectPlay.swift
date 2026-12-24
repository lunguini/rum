//
//  Wine+DirectPlay.swift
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
import os.log

/// Two programs launched together in one bottle must not copy the same DLLs at once.
private let directPlaySyncLock = NSLock()

/// Recognises programs that use DirectPlay. Games usually create it through COM, so it isn't in
/// their import table, but the class ID they pass is always somewhere in their code.
enum DirectPlayDetector {
    /// CLSID_DirectPlay and CLSID_DirectPlayLobby as stored in a binary, and the entry points of
    /// programs that link to `dplayx.dll` instead.
    static let markers: [Data] = [
        Data([0x20, 0x6D, 0xEB, 0xD1, 0x23, 0x89, 0xD0, 0x11, 0x9D, 0x97, 0x00, 0xA0, 0xC9, 0x0A, 0x43, 0xCB]),
        Data([0x10, 0xF8, 0xE8, 0x2F, 0xA5, 0xB2, 0xD0, 0x11, 0xA7, 0x87, 0x00, 0x00, 0xF8, 0x03, 0xAB, 0xFC]),
        Data("DirectPlayCreate".utf8),
        Data("DirectPlayLobbyCreate".utf8)
    ]

    /// How much to read of the files next to the program, so a folder full of large files doesn't
    /// hold up a launch.
    static let siblingByteLimit = 256 * 1024 * 1024

    /// Looks at the program and the programs and DLLs beside it: a launcher starts the real game,
    /// and some games keep their networking in a DLL.
    static func usesDirectPlay(programAt program: URL) -> Bool {
        let folder = program.deletingLastPathComponent()
        let siblings = ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []).filter { ["exe", "dll"].contains($0.pathExtension.lowercased()) }

        // The game brings its own DirectPlay, such as a wrapper: leave it to that.
        if siblings.contains(where: { $0.lastPathComponent.lowercased() == "dplayx.dll" }) { return false }
        if containsMarker(program) { return true }

        var remaining = siblingByteLimit
        let bySize = siblings
            .filter { $0.lastPathComponent != program.lastPathComponent }
            .map { (url: $0, size: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            .sorted { $0.size < $1.size }
        for sibling in bySize {
            remaining -= sibling.size
            guard remaining >= 0 else { return false }
            if containsMarker(sibling.url) { return true }
        }
        return false
    }

    /// Only 32-bit programs count: Microsoft never made a 64-bit DirectPlay.
    static func containsMarker(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), !data.isEmpty else { return false }
        let found = data.withUnsafeBytes { bytes in
            markers.contains { marker in
                marker.withUnsafeBytes { memmem(bytes.baseAddress, bytes.count, $0.baseAddress, $0.count) != nil }
            }
        }
        return found && (try? PEFile(url: file))?.architecture == .x32
    }
}

/// What a launch gets of Microsoft's DirectPlay.
struct DirectPlaySupport: Equatable, Sendable {
    static let notNeeded = DirectPlaySupport(isNeeded: false)

    var isNeeded: Bool
    /// The files to put in the bottle.
    var files: URL?
    /// Why there are none although the program needs them.
    var problem: String?
}

extension Wine {
    /// Microsoft's DirectPlay for a program that needs it, downloading it the first time. When that
    /// fails the program starts anyway, as single player works without it, and the next launch
    /// tries again. It is no problem if the bottle already has the files.
    static func directPlaySupport(
        forProgramAt url: URL, bottle: Bottle,
        onProgress: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)?
    ) async -> DirectPlaySupport {
        guard DirectPlayDetector.usesDirectPlay(programAt: url) else { return .notNeeded }
        do {
            try await DirectPlayDownloader.shared.install(progress: onProgress)
            return DirectPlaySupport(isNeeded: true, files: RumWineInstaller.directPlayFolder())
        } catch {
            Logger.wineKit.error("Starting without Microsoft's DirectPlay: \(error.localizedDescription)")
            return DirectPlaySupport(
                isNeeded: true, problem: hasMicrosoftDirectPlay(bottle) ? nil : error.localizedDescription
            )
        }
    }

    /// The log line that says which DirectPlay a program found in its bottle.
    static func directPlayInfo(_ support: DirectPlaySupport, bottle: Bottle) -> String {
        guard support.isNeeded else { return "" }
        guard !hasMicrosoftDirectPlay(bottle) else { return "DirectPlay: Microsoft\n\n" }
        return "DirectPlay: Wine, which can't host games (\(support.problem ?? "Microsoft's was not added"))\n\n"
    }

    static func hasMicrosoftDirectPlay(_ bottle: Bottle) -> Bool {
        let folder = directPlayDestination(in: bottle)
        return ["dplayx.dll", "dpwsockx.dll"].allSatisfy {
            let file = folder.appending(path: $0)
            return FileManager.default.fileExists(atPath: file.path) && !isWineBuiltin(file)
        }
    }

    /// The bottle's 32-bit system folder.
    private static func directPlayDestination(in bottle: Bottle) -> URL {
        bottle.url.appending(path: "drive_c/windows")
            .appending(path: bottle.settings.architecture == .win32 ? "system32" : "syswow64")
    }

    /// DirectPlay's helper, `dplaysvr.exe`, outlives the game and keeps its network port, so a game
    /// in another bottle can't host. Stop it once no other program runs in the bottle: a launcher
    /// can be gone while the game it started still plays.
    static func stopIdleDirectPlay(_ support: DirectPlaySupport, in bottle: Bottle) async {
        // Listing processes would start a stopped bottle again.
        guard support.isNeeded, hasWineserverSocket(forPrefix: bottle.url.path(percentEncoded: false)),
              let processes = try? await processes(in: bottle), isDirectPlayIdle(processes) else { return }
        _ = try? await runWine(["taskkill.exe", "/IM", "dplaysvr.exe", "/F"], bottle: bottle)
    }

    static func isDirectPlayIdle(_ processes: [WineProcess]) -> Bool {
        let names = Set(processes.map { $0.name.lowercased() })
        return names.contains("dplaysvr.exe")
            && names.subtracting(WineProcess.systemNames).subtracting(["dplaysvr.exe"]).isEmpty
    }

    /// Put DirectPlay into the bottle's 32-bit system folder. Only Wine's own copies are replaced,
    /// so files installed with winetricks or by hand stay as they are.
    static func installDirectPlay(from source: URL, into bottle: Bottle) throws {
        let destinationFolder = directPlayDestination(in: bottle)
        guard FileManager.default.fileExists(atPath: destinationFolder.path) else { return }

        directPlaySyncLock.lock()
        defer { directPlaySyncLock.unlock() }
        for name in DirectPlayRuntime.files.keys {
            let destination = destinationFolder.appending(path: name)
            let exists = FileManager.default.fileExists(atPath: destination.path)
            guard !exists || isWineBuiltin(destination) else { continue }
            // Through a temporary file, so a failed copy never leaves half a DLL behind.
            let temporary = destination.appendingPathExtension("tmp-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try FileManager.default.copyItem(at: source.appending(path: name), to: temporary)
            if exists {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        }
    }

    /// Wine writes a signature after the DOS header of every DLL it puts in a prefix.
    static func isWineBuiltin(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: 0x40)) != nil,
              let signature = try? handle.read(upToCount: 32) else { return false }
        return signature.starts(with: Data("Wine builtin DLL".utf8))
            || signature.starts(with: Data("Wine placeholder DLL".utf8))
    }

    /// Make Wine load the installed files. An override someone set for a file is kept.
    static func applyDirectPlayEnvironment(to environment: inout [String: String]) {
        for name in DirectPlayRuntime.files.keys.sorted() {
            // Wine leaves `.dll` off module names but keeps `.exe`.
            let module = name.hasSuffix(".dll") ? String(name.dropLast(4)) : name
            environment["WINEDLLOVERRIDES"] = dllOverrides(
                environment["WINEDLLOVERRIDES"], adding: module, order: "n,b"
            )
        }
    }
}
