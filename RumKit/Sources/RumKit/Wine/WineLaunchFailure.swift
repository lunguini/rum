//
//  WineLaunchFailure.swift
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

public struct WineLaunchFailure: Error, Equatable, LocalizedError {
    static let quickFailureInterval: TimeInterval = 3

    public enum Reason: Equatable, Sendable {
        case virtualMemoryAllocation
        case unsupportedArchitecture
        case wineServerVersionMismatch
        /// macOS privacy protection (Downloads, Desktop, Documents, removable or network
        /// volumes) refused Wine access to the program's folder.
        case folderAccessDenied
        /// The program needs newer OpenGL than the bottle's OpenGL renderer gives.
        case openGLVersionUnsupported(canUseWineMetalGL: Bool)
        case processExited(Int32)
    }

    public let reason: Reason
    public let message: String
    public let recoveryAdvice: String
    public let logURL: URL?
    /// The program reported this in one of its own error dialogs, so it failed even if it ran for a
    /// while and exited cleanly afterwards.
    var shownInProgramDialog = false

    public var recoverySuggestion: String? {
        recoveryAdvice
    }

    public var errorDescription: String? {
        if let logURL {
            let logPath = logURL.path(percentEncoded: false)
            return String(localized: "\(message) \(recoveryAdvice) Log: \(logPath)", bundle: .rumKit,
                comment: "A launch error, what to do, and the log file’s path")
        }
        return "\(message) \(recoveryAdvice)"
    }

    private static let virtualMemoryRecoveryAdvice = String(localized: """
        Kill the bottle and try again with WineD3D and enhanced sync disabled. If it keeps happening, try another Wine \
        version.
        """, bundle: .rumKit, comment: "What to do when a program fails to start")

    private static let folderAccessRecoveryAdvice = String(localized: """
        Allow Rum in System Settings → Privacy & Security → Files & Folders, or move the program out of Downloads, \
        Desktop or Documents.
        """, bundle: .rumKit, comment: "What to do when a program fails to start")

    public static func folderAccessDenied(folder: URL, logURL: URL? = nil) -> WineLaunchFailure {
        let folderName = folder.lastPathComponent
        return WineLaunchFailure(
            reason: .folderAccessDenied,
            message: String(localized: "macOS blocked Rum from reading “\(folderName)”.", bundle: .rumKit,
                comment: "Error when a program fails to start"),
            recoveryAdvice: folderAccessRecoveryAdvice,
            logURL: logURL
        )
    }

    // swiftlint:disable:next function_body_length
    public static func detect(in output: String, logURL: URL? = nil) -> WineLaunchFailure? {
        // c0000022 is STATUS_ACCESS_DENIED: the loader couldn't read a DLL next to the program.
        if output.contains("could not open working directory")
            || (output.contains("err:module:import_dll") && output.contains("(error c0000022)")) {
            return WineLaunchFailure(
                reason: .folderAccessDenied,
                message: String(localized: "macOS blocked Wine from reading the program's folder.", bundle: .rumKit,
                    comment: "Error when a program fails to start"),
                recoveryAdvice: folderAccessRecoveryAdvice,
                logURL: logURL
            )
        }
        if output.contains("WINEARCH is set to 'win32' but this is not supported in wow64 mode") {
            return WineLaunchFailure(
                reason: .unsupportedArchitecture,
                message: String(localized: "This Wine build does not support pure 32-bit bottles.", bundle: .rumKit,
                    comment: "Error when a program fails to start"),
                recoveryAdvice: String(localized: """
                    Create a 64-bit bottle for this Wine build, or install a Wine engine that supports win32 prefixes.
                    """, bundle: .rumKit, comment: "What to do when a program fails to start"),
                logURL: logURL
            )
        }
        if output.contains("wine client error") && output.contains("version mismatch") {
            return WineLaunchFailure(
                reason: .wineServerVersionMismatch,
                message: String(localized: "Wine is connected to an incompatible wineserver.", bundle: .rumKit,
                    comment: "Error when a program fails to start"),
                recoveryAdvice: String(localized: """
                    A program from another Wine engine is still running in this bottle. Use Stop Bottle in the \
                    bottle's toolbar, then try again.
                    """, bundle: .rumKit, comment: "What to do when a program fails to start"),
                logURL: logURL
            )
        }
        if containsBlockingMappingFailure(output) {
            return WineLaunchFailure(
                reason: .virtualMemoryAllocation,
                message: String(localized: "Wine failed to allocate virtual memory.", bundle: .rumKit,
                    comment: "Error when a program fails to start"),
                recoveryAdvice: virtualMemoryRecoveryAdvice,
                logURL: logURL
            )
        }
        if output.contains("err:virtual:virtual_setup_exception nested exception on signal stack") {
            return WineLaunchFailure(
                reason: .virtualMemoryAllocation,
                message: String(localized: "Wine failed while setting up virtual memory.", bundle: .rumKit,
                    comment: "Error when a program fails to start"),
                recoveryAdvice: virtualMemoryRecoveryAdvice,
                logURL: logURL
            )
        }
        // Last, so a failure that stops Wine itself wins over the program's OpenGL complaint.
        if let source = openGLFailureSource(in: output) {
            var failure = openGLVersionUnsupported(canUseWineMetalGL: true, logURL: logURL)
            failure.shownInProgramDialog = source == .dialog
            return failure
        }
        return nil
    }

    /// Output keeps being checked after an OpenGL hint, so a later failure that stops Wine itself,
    /// or the program's own error dialog, can take its place.
    var isSupersedable: Bool {
        if case .openGLVersionUnsupported = reason { return true }
        return false
    }

    func superseded(by newer: WineLaunchFailure?) -> WineLaunchFailure {
        guard let newer, newer != self else { return self }
        if !newer.isSupersedable { return newer }
        return newer.shownInProgramDialog && !shownInProgramDialog ? newer : self
    }

    private static let mappingFailureMarker = "err:virtual:try_map_free_area mmap() error Cannot allocate memory"

    /// Wine searches the address space from the top, and on recent macOS the topmost ranges below
    /// 128 TB are taken, so Wine 11 builds (Sikarugir's among them) log failed attempts there on
    /// every start and then use the next free range. Only a failure below that band means Wine
    /// actually ran out of places to map.
    static let topOfAddressSpace: UInt64 = 0x7FFF_0000_0000

    static func containsBlockingMappingFailure(_ output: String) -> Bool {
        guard output.contains(mappingFailureMarker) else { return false }
        return output.split(separator: "\n").contains { line in
            guard line.contains(mappingFailureMarker) else { return false }
            guard let start = mappingRangeStart(in: line) else { return true }
            return start < topOfAddressSpace
        }
    }

    /// The start of `range 0x<start>-0x<end>` in a `try_map_free_area` line.
    static func mappingRangeStart(in line: Substring) -> UInt64? {
        guard let range = line.range(of: "range 0x") else { return nil }
        let digits = line[range.upperBound...].prefix { $0.isHexDigit }
        return UInt64(digits, radix: 16)
    }

    public static func processExited(status: Int32, logURL: URL?) -> WineLaunchFailure {
        WineLaunchFailure(
            reason: .processExited(status),
            message: "Wine exited with status code \(status).",
            recoveryAdvice: "Check the Wine log for the full output.",
            logURL: logURL
        )
    }

    public static func failureToReport(
        detectedFailure: WineLaunchFailure?,
        terminationStatus: Int32,
        runtime: TimeInterval,
        logURL: URL? = nil
    ) -> WineLaunchFailure? {
        if let detectedFailure, terminationStatus != 0 || runtime <= quickFailureInterval {
            return detectedFailure
        }
        // The program showed a dialog saying it couldn't get the OpenGL it needs; the user then
        // closed it, so it may have run for a while and still exited cleanly. Console text alone
        // isn't enough after a clean run: programs also log OpenGL fallbacks they recover from.
        if let detectedFailure, detectedFailure.shownInProgramDialog {
            return detectedFailure
        }
        // A bare non-zero exit with no detected failure pattern is only worth surfacing if the
        // process died almost immediately. Many Windows apps exit non-zero benignly after running
        // fine for a long time (canceled installers, self-respawning launchers, games returning
        // their own codes), so anything past the quick-failure window is logged and stays quiet.
        if terminationStatus != 0 && runtime <= quickFailureInterval {
            return processExited(status: terminationStatus, logURL: logURL)
        }
        return nil
    }
}
