//
//  OpenGLRuntimeStore.swift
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

struct OpenGLRuntimeFileState: Codable, Equatable, Sendable {
    let relativePath: String
    let installedSHA256: String
    /// Whether the file that was there before was saved next to it with `backupExtension`.
    let hasBackup: Bool
}

struct BottleOpenGLRuntimeState: Codable, Equatable, Sendable {
    let version: String
    let files: [OpenGLRuntimeFileState]
}

/// Puts WineMetalGL's `opengl32.dll` and `winemetalgl.dll` into a bottle's system folders and takes
/// them out again. Kept apart from `RendererStateStore`, which owns the Direct3D DLLs, so the
/// OpenGL and Direct3D choices can change independently.
///
/// A prefix needs its own `opengl32.dll` to run OpenGL programs at all, so taking WineMetalGL out
/// puts the previous file back, or the engine's builtin if there was none. Files that changed
/// since Rum installed them are left alone, as for the Direct3D renderers.
enum OpenGLRuntimeStore {
    private static let stateFileName = ".rum-opengl-state.plist"
    static let backupExtension = "rum-opengl-orig"

    /// Make the bottle's files match its OpenGL renderer.
    static func sync(
        bottle: Bottle,
        renderer: OpenGLRenderer,
        moduleRoot: URL?,
        version: String,
        engine: WineEngine?
    ) throws {
        switch renderer {
        case .wineMetalGL:
            guard let moduleRoot else {
                throw GraphicsBackendError.unavailableOpenGL(
                    String(localized: "it isn't installed.", bundle: .rumKit,
                        comment: "Ends “WineMetalGL is unavailable: …”")
                )
            }
            try install(bottle: bottle, moduleRoot: moduleRoot, version: version, engine: engine)
        case .apple:
            try remove(bottle: bottle, engine: engine)
        }
    }

    static func install(
        bottle: Bottle,
        moduleRoot: URL,
        version: String,
        engine: WineEngine?
    ) throws {
        let previous = try load(for: bottle)
        let recorded = (previous?.files ?? []).reduce(into: [String: OpenGLRuntimeFileState]()) {
            $0[$1.relativePath] = $1
        }
        var files: [OpenGLRuntimeFileState] = []

        for (source, destination) in fileMappings(for: bottle, moduleRoot: moduleRoot) {
            guard let sourceHash = RendererStateStore.sha256(of: source) else {
                throw RendererStateError.missingReplacementFile(source.path)
            }
            let relativePath = RendererStateStore.relativePath(of: destination, to: bottle.url)
            let currentHash = RendererStateStore.sha256(of: destination)
            let record = recorded[relativePath]
            var hasBackup = record?.hasBackup ?? false

            if currentHash != sourceHash {
                if let record {
                    // Ours from an earlier version, or put back by wineboot: safe to replace.
                    // Anything else was changed by hand and is not ours to overwrite.
                    let isOurs = currentHash == record.installedSHA256 || currentHash == nil
                    guard isOurs || isEngineBuiltin(currentHash, relativePath: relativePath,
                                                    bottle: bottle, engine: engine) else {
                        throw RendererStateError.userModifiedFile(destination.path)
                    }
                } else if currentHash != nil {
                    let backup = destination.appendingPathExtension(backupExtension)
                    try? FileManager.default.removeItem(at: backup)
                    try FileManager.default.copyItem(at: destination, to: backup)
                    hasBackup = true
                }
                try replace(destination, with: source)
            }
            files.append(OpenGLRuntimeFileState(
                relativePath: relativePath, installedSHA256: sourceHash, hasBackup: hasBackup
            ))
        }

        let state = BottleOpenGLRuntimeState(version: version, files: files)
        if state != previous {
            try save(state, for: bottle)
        }
    }

    static func remove(bottle: Bottle, engine: WineEngine?) throws {
        guard let state = try load(for: bottle) else { return }
        for file in state.files {
            let destination = try RendererStateStore.destinationURL(for: file.relativePath, in: bottle)
            let backup = destination.appendingPathExtension(backupExtension)
            // A file that changed since Rum installed it belongs to someone else now. Its backup
            // stays too, as the only copy of what was there before WineMetalGL.
            guard RendererStateStore.sha256(of: destination) == file.installedSHA256 else { continue }

            if file.hasBackup, FileManager.default.fileExists(atPath: backup.path) {
                try replace(destination, with: backup)
                try? FileManager.default.removeItem(at: backup)
            } else if let builtin = engineBuiltin(for: file.relativePath, bottle: bottle, engine: engine) {
                try replace(destination, with: builtin)
            } else {
                try FileManager.default.removeItem(at: destination)
            }
        }
        try FileManager.default.removeItem(at: stateURL(for: bottle))
    }

    /// `system32` takes the bottle's native architecture and `syswow64` the 32-bit build.
    static func fileMappings(for bottle: Bottle, moduleRoot: URL) -> [(source: URL, destination: URL)] {
        let windows = bottle.url.appending(path: "drive_c/windows")
        let folders: [(source: String, destination: String)] = bottle.settings.architecture == .win32
            ? [("i386-windows", "system32")]
            : [("x86_64-windows", "system32"), ("i386-windows", "syswow64")]
        var mappings: [(source: URL, destination: URL)] = []
        for folder in folders {
            let sourceFolder = moduleRoot.appending(path: folder.source)
            let destinationFolder = windows.appending(path: folder.destination)
            guard FileManager.default.fileExists(atPath: destinationFolder.path) else { continue }
            for name in ["opengl32.dll", "winemetalgl.dll"] {
                let source = sourceFolder.appending(path: name)
                guard FileManager.default.fileExists(atPath: source.path) else { continue }
                mappings.append((source, destinationFolder.appending(path: name)))
            }
        }
        return mappings
    }

    private static func isEngineBuiltin(
        _ hash: String?,
        relativePath: String,
        bottle: Bottle,
        engine: WineEngine?
    ) -> Bool {
        guard let hash, let engine else { return false }
        return RendererStateStore.engineBuiltinURLs(
            for: relativePath, engine: engine, bottleArchitecture: bottle.settings.architecture
        ).contains { RendererStateStore.sha256(of: $0) == hash }
    }

    private static func engineBuiltin(for relativePath: String, bottle: Bottle, engine: WineEngine?) -> URL? {
        guard let engine else { return nil }
        return RendererStateStore.engineBuiltinURLs(
            for: relativePath, engine: engine, bottleArchitecture: bottle.settings.architecture
        ).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Copy through a temporary file so a failed copy never leaves a half-written DLL behind.
    private static func replace(_ destination: URL, with source: URL) throws {
        let temporary = destination.appendingPathExtension("tmp-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: source, to: temporary)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    static func load(for bottle: Bottle) throws -> BottleOpenGLRuntimeState? {
        let url = stateURL(for: bottle)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try PropertyListDecoder().decode(BottleOpenGLRuntimeState.self, from: Data(contentsOf: url))
        } catch {
            throw RendererStateError.invalidManifest(url.path)
        }
    }

    private static func save(_ state: BottleOpenGLRuntimeState, for bottle: Bottle) throws {
        try PropertyListEncoder().encode(state).write(to: stateURL(for: bottle), options: .atomic)
    }

    static func stateURL(for bottle: Bottle) -> URL {
        bottle.url.appending(path: stateFileName)
    }
}
