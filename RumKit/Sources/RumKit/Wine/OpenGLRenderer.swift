//
//  OpenGLRenderer.swift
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

/// OpenGL implementation used by a bottle. It is independent of `GraphicsBackend`, which covers
/// Direct3D: a bottle can run Direct3D through DXMT and OpenGL through WineMetalGL.
public enum OpenGLRenderer: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    /// Wine's own opengl32, drawing through Apple's OpenGL framework.
    case apple
    /// WineMetalGL's opengl32, which implements OpenGL on Metal.
    case wineMetalGL

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .apple:
            return "Apple OpenGL"
        case .wineMetalGL:
            return "WineMetalGL"
        }
    }

    public var supportedOpenGLVersions: String {
        switch self {
        case .apple:
            return String(localized: "OpenGL up to 4.1 core, 2.1 compatibility", bundle: .rumKit,
                comment: "Apple OpenGL renderer description")
        case .wineMetalGL:
            return String(localized: "OpenGL up to 4.6 core and compatibility, via Metal", bundle: .rumKit,
                comment: "WineMetalGL renderer description")
        }
    }
}

/// Whether a bottle can use an OpenGL renderer with its current engine, and why not.
public struct OpenGLRendererAvailability: Equatable, Sendable {
    public let renderer: OpenGLRenderer
    public let isAvailable: Bool
    public let reason: String?

    public init(renderer: OpenGLRenderer, isAvailable: Bool, reason: String? = nil) {
        self.renderer = renderer
        self.isAvailable = isAvailable
        self.reason = reason
    }
}
