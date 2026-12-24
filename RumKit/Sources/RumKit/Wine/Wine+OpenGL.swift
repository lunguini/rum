//
//  Wine+OpenGL.swift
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
private let openGLSyncLock = NSLock()

extension Wine {
    /// The OpenGL renderer a launch actually gets. A bottle set to WineMetalGL falls back to
    /// Apple OpenGL when the runtime is missing or the engine cannot load it, so a program that
    /// doesn't need newer OpenGL still starts.
    static func effectiveOpenGLRenderer(
        for settings: BottleSettings,
        engine: WineEngine?,
        libraryFolder: URL = RumWineInstaller.libraryFolder
    ) -> OpenGLRenderer {
        guard settings.openGLRenderer == .wineMetalGL,
              RumWineInstaller.isWineMetalGLInstalled(in: libraryFolder),
              RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: engine).isAvailable else {
            return .apple
        }
        return .wineMetalGL
    }

    /// Add WineMetalGL to a launch environment. Call it last, after the Direct3D overrides and the
    /// caller's own variables: it only adds to them, and an `opengl32` override someone set
    /// explicitly is kept.
    ///
    /// Wine finds `winemetalgl.so` through the module root on `WINEDLLPATH`; `opengl32=n,b` picks
    /// the forwarding opengl32 in the prefix, and falls back to Wine's own when it isn't there.
    static func applyOpenGLEnvironment(
        to environment: inout [String: String],
        settings: BottleSettings,
        engine: WineEngine?,
        libraryFolder: URL = RumWineInstaller.libraryFolder
    ) {
        guard effectiveOpenGLRenderer(for: settings, engine: engine, libraryFolder: libraryFolder) == .wineMetalGL,
              let moduleRoot = RumWineInstaller.wineMetalGLModuleRoot(in: libraryFolder) else {
            return
        }
        let paths = (environment["WINEDLLPATH"] ?? "").split(separator: ":").map(String.init)
        if !paths.contains(moduleRoot.path) {
            environment["WINEDLLPATH"] = ([moduleRoot.path] + paths).joined(separator: ":")
        }
        environment["WINEDLLOVERRIDES"] = dllOverrides(
            environment["WINEDLLOVERRIDES"], adding: "opengl32", order: "n,b"
        )
    }

    /// Append `module=order` to a `WINEDLLOVERRIDES` value unless it already names the module.
    /// Entries are `;`-separated, each a `,`-separated module list followed by `=order`.
    static func dllOverrides(_ existing: String?, adding module: String, order: String) -> String {
        let existing = existing ?? ""
        let entries = existing.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        let named = entries.flatMap { entry -> [String] in
            let modules = entry.split(separator: "=", maxSplits: 1).first ?? ""
            return modules.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces).lowercased()
            }
        }
        guard !named.contains(module.lowercased()) else { return existing }
        let addition = "\(module)=\(order)"
        return entries.isEmpty ? addition : (entries + [addition]).joined(separator: ";")
    }

    /// Fit an OpenGL failure to the bottle: no hint when it already uses WineMetalGL, and the
    /// engine change it needs first when its engine can't load WineMetalGL.
    static func openGLFailure(_ failure: WineLaunchFailure?, bottle: Bottle, engine: WineEngine) -> WineLaunchFailure? {
        guard let failure, case .openGLVersionUnsupported = failure.reason else { return failure }
        // Only stay quiet when WineMetalGL really is in the bottle, not merely selected.
        let installed = (try? OpenGLRuntimeStore.load(for: bottle)) != nil
        if installed, effectiveOpenGLRenderer(for: bottle.settings, engine: engine) == .wineMetalGL { return nil }
        let availability = RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: engine)
        var fitted = WineLaunchFailure.openGLVersionUnsupported(
            canUseWineMetalGL: availability.isAvailable, logURL: failure.logURL
        )
        fitted.shownInProgramDialog = failure.shownInProgramDialog
        return fitted
    }

    /// `prepareOpenGLRenderer`, and DirectPlay's files if the program needs them, for a launch
    /// holding the bottle's renderer lock. Gives the lock back when OpenGL's DLLs can't be put in
    /// place; without DirectPlay the program still starts.
    static func prepareRuntimes(
        for bottle: Bottle, engine: WineEngine, bottleBackend: GraphicsBackend, directPlay: URL?
    ) async throws {
        if let directPlay {
            do {
                try installDirectPlay(from: directPlay, into: bottle)
            } catch {
                Logger.wineKit.error("Couldn't add DirectPlay to the bottle: \(error.localizedDescription)")
            }
        }
        do {
            try prepareOpenGLRenderer(for: bottle, engine: engine)
        } catch {
            await RendererExecutionCoordinator.shared.release(bottlePath: bottle.url.path, backend: bottleBackend)
            throw error
        }
    }

    /// Bring the bottle's OpenGL DLLs in line with its setting. Runs on every launch, after any
    /// wineboot; when nothing changed it only compares hashes. Programs already running keep the
    /// DLLs they loaded, because files are replaced rather than rewritten.
    static func prepareOpenGLRenderer(for bottle: Bottle, engine: WineEngine) throws {
        let renderer = effectiveOpenGLRenderer(for: bottle.settings, engine: engine)
        openGLSyncLock.lock()
        defer { openGLSyncLock.unlock() }
        try OpenGLRuntimeStore.sync(
            bottle: bottle,
            renderer: renderer,
            moduleRoot: RumWineInstaller.wineMetalGLModuleRoot(),
            version: RumWineInstaller.installedWineMetalGLVersion() ?? "",
            engine: engine
        )
    }
}
