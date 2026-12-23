//
//  Wine+Commands.swift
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

/// Shell commands that run Wine the way Rum would, for Terminal and app shortcuts.
extension Wine {
    /// A shell command that runs the program at `url` in `bottle`. Every path, argument and
    /// environment value is single-quoted, so the command is safe to paste into a shell script
    /// or a Terminal `do script`.
    public static func generateRunCommand(
        at url: URL, bottle: Bottle, args: [String], environment: [String: String],
        graphicsBackend: GraphicsBackend? = nil
    ) -> String {
        let engine = try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        let vulkan = engine.map { RumWineInstaller.vulkanEnvironment(forProgramAt: url, engine: $0) } ?? [:]
        let env = constructWineEnvironment(
            for: bottle, environment: vulkan.merging(environment) { $1 }, engine: engine,
            graphicsBackend: graphicsBackend
        )
        let assignments = env.sorted(by: { $0.key < $1.key })
            .filter { isShellVariableName($0.key) }
            .map { "\($0.key)=\($0.value.shellQuoted)" }
        let words = [wineBinary(for: bottle).path.shellQuoted, "start", "/wait", "/unix", url.path.shellQuoted]
            + args.map(\.shellQuoted)
        return (assignments + words).joined(separator: " ")
    }

    /// `export` statements for `eval`, setting up a shell to run Wine in `bottle`.
    public static func generateTerminalEnvironmentCommand(bottle: Bottle) -> String {
        let env = constructWineEnvironment(for: bottle)
        var cmd = "export WINE=\(wineBinary(for: bottle).path.shellQuoted)"
        for (key, value) in env.sorted(by: { $0.key < $1.key }) where isShellVariableName(key) {
            cmd += "\nexport \(key)=\(value.shellQuoted)"
        }

        return cmd
    }

    /// Whether `name` can be assigned in a POSIX shell (`[A-Za-z_][A-Za-z0-9_]*`). Other keys
    /// would be run as commands, so they are left out.
    static func isShellVariableName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
    }
}
