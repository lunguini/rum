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
import os.log

extension Program {
    public func run(onStarted: (@Sendable () -> Void)? = nil, onFinished: (@Sendable () -> Void)? = nil) {
        if NSEvent.modifierFlags.contains(.shift) {
            self.runInTerminal()
        } else {
            self.runInWine(onStarted: onStarted, onFinished: onFinished)
        }
    }

    func runInWine(onStarted: (@Sendable () -> Void)? = nil, onFinished: (@Sendable () -> Void)? = nil) {
        let arguments = settings.arguments.split { $0.isWhitespace }.map(String.init)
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

    public func generateTerminalCommand() -> String {
        return Wine.generateRunCommand(
            at: self.url, bottle: bottle, args: settings.arguments, environment: generateEnvironment(),
            graphicsBackend: graphicsBackend
        )
    }

    public func runInTerminal() {
        let wineCmd = generateTerminalCommand().replacingOccurrences(of: "\\", with: "\\\\")

        let script = """
        tell application "Terminal"
            activate
            do script "\(wineCmd)"
        end tell
        """

        Task.detached(priority: .userInitiated) {
            var error: NSDictionary?
            guard let appleScript = NSAppleScript(source: script) else { return }
            appleScript.executeAndReturnError(&error)

            if let error = error {
                Logger.wineKit.error("Failed to run terminal script \(error)")
                guard let description = error["NSAppleScriptErrorMessage"] as? String else { return }
                await self.showRunError(message: String(describing: description))
            }
        }
    }

    /// `relaunch` starts the program again the way it was started, for actions that fix the problem.
    @MainActor private func showRunError(
        message: String, action: RunErrorAction = .none, relaunch: (() -> Void)? = nil
    ) {
        let alert = NSAlert()
        alert.messageText = String(localized: "alert.message")
        alert.informativeText = String(localized: "alert.info")
        + " \(self.url.lastPathComponent): "
        + message
        alert.alertStyle = .critical
        if let title = action.buttonTitle {
            alert.addButton(withTitle: title)
            alert.addButton(withTitle: String(localized: "button.cancel"))
        } else {
            alert.addButton(withTitle: String(localized: "button.ok"))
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
        case .privacySettings: return "Open Privacy Settings"
        case .useWineMetalGL: return "Use WineMetalGL and Relaunch"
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
                self.showRunError(message: "WineMetalGL could not be installed: \(error.localizedDescription)")
            }
        }
    }
}
