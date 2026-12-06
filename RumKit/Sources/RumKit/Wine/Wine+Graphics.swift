//
//  Wine+Graphics.swift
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
    public static func enableDXVK(bottle: Bottle) throws {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        try RendererStateStore.applyDXVK(
            bottle: bottle,
            sourceRoot: Wine.dxvkFolder,
            engine: engine
        )
    }

    static func prepareGraphicsBackend(_ backend: GraphicsBackend, for bottle: Bottle) throws {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        try prepareGraphicsBackend(backend, for: bottle, engine: engine)
    }

    static func prepareGraphicsBackend(
        _ backend: GraphicsBackend,
        for bottle: Bottle,
        engine: WineEngine
    ) throws {
        switch backend {
        case .wineD3D:
            try RendererStateStore.restoreRenderer(
                bottle: bottle,
                sourceRoot: Wine.dxvkFolder,
                engine: engine
            )
        case .dxvk:
            try RendererStateStore.applyDXVK(
                bottle: bottle,
                sourceRoot: Wine.dxvkFolder,
                engine: engine
            )
        case .dxmt:
            let capabilities = RumWineInstaller.graphicsCapabilities(for: engine)
            guard let root = capabilities.dxmtRootURL else {
                let engineName = engine.displayName
                throw GraphicsBackendError.unavailable(
                    backend,
                    String(localized: "Wine engine \(engineName) has no compatible DXMT payload.", bundle: .rumKit,
                        comment: "Why a renderer can't be used")
                )
            }
            try RendererStateStore.applyDXMT(
                bottle: bottle,
                sourceRoot: root,
                engine: engine
            )
        case .d3dmetal:
            let capabilities = RumWineInstaller.graphicsCapabilities(for: engine)
            guard let root = capabilities.d3dmetalRootURL else {
                let engineName = engine.displayName
                throw GraphicsBackendError.unavailable(
                    backend,
                    String(localized: "Wine engine \(engineName) has no compatible D3DMetal payload.", bundle: .rumKit,
                        comment: "Why a renderer can't be used")
                )
            }
            try RendererStateStore.applyD3DMetal(
                bottle: bottle,
                sourceRoot: root,
                engine: engine
            )
        }
    }

    /// Restore the renderer files previously managed by Rum. A file is never removed when it no
    /// longer matches the installed artifact, which protects a user replacement from being
    /// silently discarded.
    public static func disableDXVK(bottle: Bottle) throws {
        try RendererStateStore.restoreRenderer(
            bottle: bottle,
            sourceRoot: Wine.dxvkFolder,
            engine: try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        )
    }

    static func validateGraphicsBackend(_ backend: GraphicsBackend, for bottle: Bottle) throws {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        try validateGraphicsBackend(backend, for: bottle, engine: engine)
    }

    static func validateGraphicsBackend(
        _ backend: GraphicsBackend,
        for bottle: Bottle,
        engine: WineEngine
    ) throws {
        if backend.requiresWin64 && bottle.settings.architecture != .win64 {
            throw GraphicsBackendError.unsupportedArchitecture(backend, bottle.settings.architecture)
        }

        if backend == .wineD3D {
            return
        }

        if backend == .dxvk {
            guard RumWineInstaller.isDXVKInstalled(for: bottle.settings.architecture) else {
                throw GraphicsBackendError.unavailable(
                    backend, String(localized: "DXVK is not installed.", bundle: .rumKit,
                        comment: "Why a renderer can't be used")
                )
            }
            return
        }

        let availability = RumWineInstaller.graphicsCapabilities(for: engine).availability(
            for: backend,
            architecture: bottle.settings.architecture,
            dxvkInstalled: false
        )
        guard availability.isAvailable else {
            let reason = availability.reason ?? String(localized: "No compatible runtime was found.", bundle: .rumKit,
                comment: "Why a renderer can't be used")
            let engineName = engine.displayName
            throw GraphicsBackendError.unavailable(
                backend,
                String(localized: "Wine engine \(engineName): \(reason)", bundle: .rumKit,
                    comment: "A Wine engine and why a renderer can’t be used with it")
            )
        }
    }
}
