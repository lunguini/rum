//
//  Program+Extensions.swift
//  Rum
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
import AppKit

extension Program {
    public func run(onStarted: (@Sendable () -> Void)? = nil, onFinished: (@Sendable () -> Void)? = nil) {
        if NSEvent.modifierFlags.contains(.shift) {
            Task { @MainActor in
                if let message = self.runInTerminal() {
                    self.showRunError(message: message)
                }
            }
        } else {
            self.runInWine(onStarted: onStarted, onFinished: onFinished)
        }
    }

    func runInWine(onStarted: (@Sendable () -> Void)? = nil, onFinished: (@Sendable () -> Void)? = nil) {
        let arguments = self.arguments
        let environment = generateEnvironment()
        let programURL = self.url
        let programName = self.name
        let graphicsBackend = self.graphicsBackend

        self.bottle.recordRun(url: programURL, name: programName)
        DispatchQueue.main.async { self.bottle.programDidStart(programURL) }

        Task.detached(priority: .userInitiated) {
            do {
                let bottle = self.bottle
                let folder = programURL.deletingLastPathComponent()
                guard FolderAccess.canRead(folder) else {
                    throw WineLaunchFailure.folderAccessDenied(folder: folder)
                }
                try await Wine.runProgram(
                    at: self.url, args: arguments, bottle: bottle, environment: environment,
                    graphicsBackend: graphicsBackend,
                    onDownload: { received, expected in
                        DispatchQueue.main.async {
                            bottle.programDownloadDidProgress(programURL, received: received, expected: expected)
                        }
                    },
                    onDirectPlayMissing: { reason in
                        DispatchQueue.main.async { self.showDirectPlayNotice(reason: reason) }
                    },
                    onStarted: {
                        DispatchQueue.main.async { bottle.programDidLaunch(programURL) }
                        onStarted?()
                    }
                )
            } catch {
                let errorMessage = error.localizedDescription
                let action = RunErrorAction(for: error)
                DispatchQueue.main.async {
                    self.showRunError(message: errorMessage, action: action) {
                        self.runInWine(onStarted: onStarted, onFinished: onFinished)
                    }
                }
            }
            DispatchQueue.main.async { self.bottle.programDidExit(programURL) }
            onFinished?()
        }
    }

    /// The program's launch arguments from its settings, split on whitespace.
    public var arguments: [String] {
        settings.arguments.split { $0.isWhitespace }.map(String.init)
    }

    /// A shell command that runs the program, with `arguments` (by default the program's own).
    public func generateTerminalCommand(arguments: [String]? = nil) -> String {
        return Wine.generateRunCommand(
            at: self.url, bottle: bottle, args: arguments ?? self.arguments, environment: generateEnvironment(),
            graphicsBackend: graphicsBackend
        )
    }

    /// Opens Terminal running the program. Returns the error message if the script failed.
    @MainActor @discardableResult
    public func runInTerminal(arguments: [String]? = nil) -> String? {
        AppleScript.run(AppleScript.terminalScript(running: generateTerminalCommand(arguments: arguments)))
    }

    /// `relaunch` starts the program again the way it was started, for actions that fix the problem.
    @MainActor private func showRunError(
        message: String, action: RunErrorAction = .none, relaunch: (() -> Void)? = nil
    ) {
        let alert = NSAlert()
        alert.messageText = String(localized: "alert.message", bundle: .rumKit)
        alert.informativeText = String(localized: "alert.info", bundle: .rumKit)
        + " \(self.url.lastPathComponent): "
        + message
        alert.alertStyle = .critical
        if let title = action.buttonTitle {
            alert.addButton(withTitle: title)
            alert.addButton(withTitle: String(localized: "button.cancel", bundle: .rumKit))
        } else {
            alert.addButton(withTitle: String(localized: "button.ok", bundle: .rumKit))
        }
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            switch action {
            case .privacySettings:
                if let url = FolderAccess.privacySettingsURL { NSWorkspace.shared.open(url) }
            case .useWineMetalGL:
                self.switchToWineMetalGL(thenRelaunch: relaunch ?? { self.runInWine() })
            case .none:
                break
            }
        }
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }
}

/// The extra button a launch error offers, if any.
enum RunErrorAction {
    case none
    case privacySettings
    case useWineMetalGL

    init(for error: Error) {
        switch (error as? WineLaunchFailure)?.reason {
        case .folderAccessDenied:
            self = .privacySettings
        case .openGLVersionUnsupported(canUseWineMetalGL: true):
            self = .useWineMetalGL
        default:
            self = .none
        }
    }

    var buttonTitle: String? {
        switch self {
        case .none: return nil
        case .privacySettings: return String(localized: "Open Privacy Settings", bundle: .rumKit,
            comment: "Button in a launch error")
        case .useWineMetalGL: return String(localized: "Use WineMetalGL and Relaunch", bundle: .rumKit,
            comment: "Button in a launch error")
        }
    }
}

extension Program {
    /// Install WineMetalGL when needed, switch the bottle to it, and start the program again. The
    /// setting only changes once WineMetalGL is in place, so a failed download changes nothing.
    @MainActor func switchToWineMetalGL(thenRelaunch relaunch: @escaping () -> Void) {
        Task { @MainActor in
            do {
                if !RumWineInstaller.isWineMetalGLInstalled() {
                    try await RumWineInstaller.downloadAndInstallWineMetalGL()
                }
                self.bottle.settings.openGLRenderer = .wineMetalGL
                relaunch()
            } catch {
                let reason = error.localizedDescription
                self.showRunError(message: String(localized: "WineMetalGL could not be installed: \(reason)",
                    bundle: .rumKit, comment: "Error; the value says why"))
            }
        }
    }
}

/// Programs whose missing DirectPlay was already reported since Rum started.
@MainActor private var directPlayNoticesShown: Set<URL> = []

extension Program {
    /// Says that multiplayer won't work this time. The program is starting anyway, so once is enough.
    @MainActor func showDirectPlayNotice(reason: String) {
        guard directPlayNoticesShown.insert(url).inserted else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Multiplayer may not work in \(name)", bundle: .rumKit,
            comment: "Alert title; the value is a program")
        alert.informativeText = String(localized: """
            Microsoft's DirectPlay could not be downloaded: \(reason) Rum tries again the next time you start it.
            """, bundle: .rumKit, comment: "The value is an error, as a full sentence")
        alert.addButton(withTitle: String(localized: "button.ok", bundle: .rumKit))
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}
