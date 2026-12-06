//
//  WineLaunchFailure+OpenGL.swift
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

extension WineLaunchFailure {
    /// A program that asked for more OpenGL than Apple's OpenGL gives (2.1 compatibility, 4.1
    /// core). `canUseWineMetalGL` says whether the bottle's engine can switch to WineMetalGL.
    public static func openGLVersionUnsupported(canUseWineMetalGL: Bool, logURL: URL? = nil) -> WineLaunchFailure {
        WineLaunchFailure(
            reason: .openGLVersionUnsupported(canUseWineMetalGL: canUseWineMetalGL),
            message: "This program needs a newer OpenGL than Apple's OpenGL provides.",
            recoveryAdvice: canUseWineMetalGL
                ? "Use WineMetalGL, which supports OpenGL up to 4.6: choose it under the bottle's "
                    + "Graphics → OpenGL, then launch the program again."
                : "WineMetalGL supports OpenGL up to 4.6 but needs a Wine 11 engine: choose one in "
                    + "Configuration → Runtime, then WineMetalGL under Graphics → OpenGL.",
            logURL: logURL
        )
    }

    /// Whether the output says the program couldn't get the OpenGL version it needs. The program
    /// reports this itself, in an error dialog (logged by Wine's `msgbox` channel) or on its
    /// console, so Wine's own debug lines are skipped: WineD3D's OpenGL messages are about
    /// Direct3D and WineMetalGL wouldn't help there.
    static func mentionsUnsupportedOpenGL(_ output: String) -> Bool {
        output.split(separator: "\n").contains { line in
            guard isProgramMessage(line) else { return false }
            return isOpenGLVersionFailure(line.lowercased())
        }
    }

    private static func isProgramMessage(_ line: Substring) -> Bool {
        if line.contains(":trace:msgbox:") { return true }
        // Wine debug lines look like `0024:err:channel:function ...`.
        let parts = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[0].allSatisfy(\.isHexDigit) else { return true }
        return !["err", "warn", "fixme", "trace"].contains(parts[1])
    }

    private static let failureWords = [
        "require", "not support", "unsupported", "doesn't support", "does not support",
        "failed to create", "could not create", "couldn't create", "unable to create",
        "or higher", "or newer", "or later", "at least", "minimum", "too old", "unavailable",
        "not available", "insufficient"
    ]

    static func isOpenGLVersionFailure(_ line: String) -> Bool {
        // LWJGL (Minecraft and other Java games) when no suitable OpenGL pixel format exists.
        if line.contains("pixel format not accelerated") { return true }
        let mentionsGL = line.contains("opengl") || line.contains("gl context")
            || line.contains("wgl_arb_create_context")
        return mentionsGL && failureWords.contains { line.contains($0) }
    }
}
