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
            message: String(localized: "This program needs a newer OpenGL than Apple's OpenGL provides.",
                bundle: .rumKit, comment: "Error when a program fails to start"),
            recoveryAdvice: canUseWineMetalGL
                ? String(localized: """
                    Use WineMetalGL, which supports OpenGL up to 4.6: choose it under the bottle's Graphics → OpenGL, \
                    then launch the program again.
                    """, bundle: .rumKit, comment: "What to do when a program fails to start")
                : String(localized: """
                    WineMetalGL supports OpenGL up to 4.6 but needs a Wine 11 engine: choose one in Configuration → \
                    Runtime, then WineMetalGL under Graphics → OpenGL.
                    """, bundle: .rumKit, comment: "What to do when a program fails to start"),
            logURL: logURL
        )
    }

    enum OpenGLFailureSource: Equatable {
        /// One of the program's error dialogs, logged by Wine's `msgbox` channel.
        case dialog
        /// The program's console output.
        case console
    }

    /// Where the output says the program couldn't get the OpenGL version it needs, if it does.
    /// The program reports this itself, in an error dialog or on its console, so Wine's own debug
    /// lines are skipped: WineD3D's OpenGL messages are about Direct3D, where WineMetalGL wouldn't
    /// help.
    static func openGLFailureSource(in output: String) -> OpenGLFailureSource? {
        var source: OpenGLFailureSource?
        for line in output.split(separator: "\n") {
            if line.contains(":trace:msgbox:") {
                if isOpenGLVersionFailure(line.lowercased()) { return .dialog }
            } else if !isWineDebugLine(line), isOpenGLVersionFailure(line.lowercased()) {
                source = .console
            }
        }
        return source
    }

    /// Wine's own lines: `0024:err:channel:…`, with `+pid` (`0020:0024:…`) or `+timestamp`
    /// (`1577688.137:0020:0024:…`) prefixes and thread ids of any length.
    static func isWineDebugLine(_ line: Substring) -> Bool {
        var parts = Array(line.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false))
        if let first = parts.first, first.contains("."), first.allSatisfy({ $0.isNumber || $0 == "." }) {
            parts.removeFirst()
        }
        let isID: (Substring) -> Bool = { !$0.isEmpty && $0.allSatisfy(\.isHexDigit) }
        return [1, 2].contains { idCount in
            parts.count > idCount && parts.prefix(idCount).allSatisfy(isID)
                && ["err", "warn", "fixme", "trace"].contains(String(parts[idCount]))
        }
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
