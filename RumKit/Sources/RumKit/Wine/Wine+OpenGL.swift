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
        if effectiveOpenGLRenderer(for: bottle.settings, engine: engine) == .wineMetalGL { return nil }
        let availability = RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: engine)
        return .openGLVersionUnsupported(canUseWineMetalGL: availability.isAvailable, logURL: failure.logURL)
    }

    /// Bring the bottle's OpenGL DLLs in line with its setting. Runs with the bottle's renderer
    /// lock held and after any wineboot, like the Direct3D preparation.
    static func prepareOpenGLRenderer(for bottle: Bottle, engine: WineEngine) throws {
        let renderer = effectiveOpenGLRenderer(for: bottle.settings, engine: engine)
        try OpenGLRuntimeStore.sync(
            bottle: bottle,
            renderer: renderer,
            moduleRoot: RumWineInstaller.wineMetalGLModuleRoot(),
            version: RumWineInstaller.installedWineMetalGLVersion() ?? "",
            engine: engine
        )
    }
}
