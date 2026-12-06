//
//  GraphicsBackend.swift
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

/// Direct3D translation path used by a bottle.
///
/// `dxvk` is retained as a case name and as a compatibility property on `BottleSettings` because
/// it is already part of Rum's on-disk format. New code should use this enum instead of a Boolean.
public enum GraphicsBackend: String, Codable, CaseIterable, Equatable, Sendable {
    case wineD3D
    case dxvk
    case dxmt
    case d3dmetal

    public var displayName: String {
        switch self {
        case .wineD3D:
            return "WineD3D"
        case .dxvk:
            return "DXVK"
        case .dxmt:
            return "DXMT"
        case .d3dmetal:
            return "D3DMetal"
        }
    }

    /// Whether the current supported runtime contract requires a 64-bit Windows prefix.
    /// DXVK and WineD3D remain available for the legacy 32-bit path.
    public var requiresWin64: Bool {
        switch self {
        case .wineD3D, .dxvk:
            return false
        case .dxmt, .d3dmetal:
            return true
        }
    }

    public var supportedDirectXVersions: String {
        switch self {
        case .wineD3D:
            return String(localized: "Wine's built-in Direct3D implementation", bundle: .rumKit,
                comment: "WineD3D renderer description")
        case .dxvk:
            return String(localized: "Direct3D 9/10/11 via Vulkan", bundle: .rumKit,
                comment: "DXVK renderer description")
        case .dxmt:
            return String(localized: "Direct3D 10/11 via Metal", bundle: .rumKit, comment: "DXMT renderer description")
        case .d3dmetal:
            return String(localized: "Direct3D 11/12 via Metal", bundle: .rumKit,
                comment: "D3DMetal renderer description")
        }
    }

    /// CrossOver's bottle environment uses a different spelling for the WineD3D backend.
    var crossOverValue: String {
        switch self {
        case .wineD3D:
            return "wined3d"
        case .dxvk:
            return "dxvk"
        case .dxmt:
            return "dxmt"
        case .d3dmetal:
            return "d3dmetal"
        }
    }
}

public enum GraphicsBackendError: Error, LocalizedError, Equatable, Sendable {
    case unavailable(GraphicsBackend, String)
    case unsupportedArchitecture(GraphicsBackend, BottleArchitecture)
    case conflictingBackend(String, GraphicsBackend, GraphicsBackend)
    case unavailableOpenGL(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let backend, let reason):
            let name = backend.displayName
            return String(localized: "\(name) is unavailable: \(reason) \(recoveryAdvice)", bundle: .rumKit,
                comment: "Error: a renderer, why it can’t be used, and what to do")
        case .unsupportedArchitecture(let backend, let architecture):
            let name = backend.displayName
            let bottleKind = architecture.pretty()
            return String(localized: """
                \(name) does not support \(bottleKind) bottles. Use a 64-bit bottle or choose WineD3D/DXVK.
                """, bundle: .rumKit, comment: "Error: a renderer and a bottle architecture such as “32-bit legacy”")
        case .conflictingBackend(let bottlePath, let active, let requested):
            let activeName = active.displayName
            let requestedName = requested.displayName
            return String(localized: """
                Bottle \(bottlePath) is already running with \(activeName); cannot start \(requestedName) \
                concurrently.
                """, bundle: .rumKit, comment: "Error: a bottle folder and two renderers")
        case .unavailableOpenGL(let reason):
            return String(localized: """
                WineMetalGL is unavailable: \(reason) Choose Apple OpenGL in the bottle's Graphics settings, or \
                install WineMetalGL.
                """, bundle: .rumKit, comment: "Error: the value says why")
        }
    }

    private var recoveryAdvice: String {
        switch self {
        case .unavailable(let backend, _):
            switch backend {
            case .wineD3D:
                return ""
            case .dxvk:
                return String(localized: "Install DXVK or choose WineD3D.", bundle: .rumKit,
                    comment: "Advice when DXVK can’t be used")
            case .dxmt, .d3dmetal:
                return String(localized: """
                    Select a Wine engine with Metal support in Configuration → Runtime, or choose another renderer.
                    """, bundle: .rumKit, comment: "Advice when a Metal renderer can’t be used")
            }
        case .unsupportedArchitecture, .conflictingBackend, .unavailableOpenGL:
            return ""
        }
    }
}

/// Result shown by the UI and used to prevent a backend from being selected when its runtime is
/// not present or when the active Wine engine cannot load it.
public struct GraphicsBackendAvailability: Identifiable, Equatable, Sendable {
    public let backend: GraphicsBackend
    public let isAvailable: Bool
    public let reason: String?

    public var id: GraphicsBackend { backend }

    public init(backend: GraphicsBackend, isAvailable: Bool, reason: String? = nil) {
        self.backend = backend
        self.isAvailable = isAvailable
        self.reason = reason
    }
}

/// Static information discovered from a particular Wine tree. This is deliberately
/// separate from `GraphicsBackendAvailability`: a tree may contain a payload which is only a
/// candidate until a runtime canary has proved that it loads.
public struct WineGraphicsCapabilities: Equatable, Sendable {
    public let engineID: String
    public let engineName: String
    public let wineRootURL: URL
    public let macDriverExportsRequiredAPI: Bool
    public let dxmtRootURL: URL?
    public let d3dmetalRootURL: URL?

    public var supportsDXMT: Bool {
        macDriverExportsRequiredAPI && dxmtRootURL != nil
    }

    public var supportsD3DMetal: Bool {
        macDriverExportsRequiredAPI && d3dmetalRootURL != nil
    }

    public init(
        engineID: String,
        engineName: String,
        wineRootURL: URL,
        macDriverExportsRequiredAPI: Bool,
        dxmtRootURL: URL?,
        d3dmetalRootURL: URL?
    ) {
        self.engineID = engineID
        self.engineName = engineName
        self.wineRootURL = wineRootURL
        self.macDriverExportsRequiredAPI = macDriverExportsRequiredAPI
        self.dxmtRootURL = dxmtRootURL
        self.d3dmetalRootURL = d3dmetalRootURL
    }

    // swiftlint:disable:next function_body_length
    public func availability(
        for backend: GraphicsBackend,
        architecture: BottleArchitecture,
        dxvkInstalled: Bool
    ) -> GraphicsBackendAvailability {
        if backend.requiresWin64 && architecture != .win64 {
            return GraphicsBackendAvailability(
                backend: backend,
                isAvailable: false,
                reason: String(localized: "Only 64-bit prefixes are supported by this backend.", bundle: .rumKit,
                    comment: "Why a renderer can't be used")
            )
        }

        switch backend {
        case .wineD3D:
            return GraphicsBackendAvailability(backend: backend, isAvailable: true)
        case .dxvk:
            return GraphicsBackendAvailability(
                backend: backend,
                isAvailable: dxvkInstalled,
                reason: dxvkInstalled ? nil : String(localized: "DXVK is not installed.", bundle: .rumKit,
                    comment: "Why a renderer can't be used")
            )
        case .dxmt:
            if !macDriverExportsRequiredAPI {
                return GraphicsBackendAvailability(
                    backend: backend,
                    isAvailable: false,
                    reason: String(localized: """
                        The selected Wine engine does not export DXMT's required macOS driver API.
                        """, bundle: .rumKit, comment: "Why a renderer can't be used")
                )
            }
            return GraphicsBackendAvailability(
                backend: backend,
                isAvailable: supportsDXMT,
                reason: supportsDXMT ? nil : String(localized: """
                    No compatible DXMT payload was found in the selected Wine engine.
                    """, bundle: .rumKit, comment: "Why a renderer can't be used")
            )
        case .d3dmetal:
            if !macDriverExportsRequiredAPI {
                return GraphicsBackendAvailability(
                    backend: backend,
                    isAvailable: false,
                    reason: String(localized: """
                        The selected Wine engine does not expose the required Metal integration.
                        """, bundle: .rumKit, comment: "Why a renderer can't be used")
                )
            }
            return GraphicsBackendAvailability(
                backend: backend,
                isAvailable: supportsD3DMetal,
                reason: supportsD3DMetal
                    ? nil
                    : String(localized: "No complete GPTK/D3DMetal payload was found in the selected Wine engine.",
                        bundle: .rumKit, comment: "Why a renderer can't be used")
            )
        }
    }
}
