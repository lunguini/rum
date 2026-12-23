//
//  AudioCapturePermission.swift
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

/// macOS's "System Audio Recording" permission, which process taps need. Without it a tap captures
/// silence while still muting the process, so Rum never taps until the permission is granted.
///
/// macOS has no public call to read it; like other per-app volume tools, this asks the private TCC
/// framework, and treats the answer as unknown when that isn't there.
public enum AudioCapturePermission: Sendable {
    case granted
    case denied
    case unknown

    private static var service: CFString { "kTCCServiceAudioCapture" as CFString }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Completion = @convention(block) (Bool) -> Void
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping Completion) -> Void

    /// Loaded once and never closed, so reading it from any thread is safe.
    nonisolated(unsafe) private static let tcc: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW
    )

    public static var current: AudioCapturePermission {
        guard let tcc, let symbol = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    /// Asks macOS, which shows its prompt the first time. Calls back with whether it's granted.
    public static func request(_ completion: @escaping @Sendable (Bool) -> Void) {
        guard let tcc, let symbol = dlsym(tcc, "TCCAccessRequest") else {
            completion(false)
            return
        }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { granted in completion(granted) }
    }

    /// Privacy & Security → Screen & System Audio Recording.
    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
    )
}
