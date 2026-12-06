//
//  Wine+StopServers.swift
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
import os.log

extension Wine {
    /// Stops a bottle's wineserver, whichever engine started it.
    ///
    /// A wineserver only answers to its own Wine version. After switching engines, the new
    /// engine's `wineserver -k` can't stop a server the old one left running, and every launch
    /// then fails with "version mismatch". So ask each installed engine to stop it; the ones that
    /// didn't start it just fail quietly.
    public static func stopAllWineservers(for bottle: Bottle) async {
        let prefix = bottle.url.path(percentEncoded: false)
        // Asking every engine costs one Rosetta process each, so only do it while a server is
        // listening. A server whose socket was replaced is still found by PID below.
        let servers = hasWineserverSocket(forPrefix: prefix)
            ? Set(RumWineInstaller.installedWineEngines().filter(\.isAvailable).map(\.wineserverBinaryURL))
            : []
        await withTaskGroup(of: Void.self) { group in
            for server in servers {
                group.addTask { await stopWineserver(server, prefix: prefix) }
            }
        }
        let orphans = wineserverPIDs(forPrefix: prefix)
        for pid in orphans { kill(pid, SIGTERM) }
        Logger.wineKit.debug("Stopped wineservers: \(servers.count) engine(s), \(orphans.count) by PID")
    }

    /// The wineservers still serving `prefix`. A wineserver works from
    /// `/tmp/.wine-<uid>/server-<device>-<inode>` of its prefix. If its lock file was replaced, for
    /// example by a launch with another engine, `wineserver -k` can't find it any more, so look
    /// for the process by that folder instead.
    static func wineserverPIDs(forPrefix prefix: String) -> [pid_t] {
        guard let serverDir = wineserverDirectory(forPrefix: prefix) else { return [] }

        let lsof = Process()
        lsof.executableURL = URL(filePath: "/usr/sbin/lsof")
        lsof.arguments = ["-a", "-d", "cwd", "-c", "wineserver", "-Fpn"]
        let pipe = Pipe()
        lsof.standardOutput = pipe
        lsof.standardError = FileHandle.nullDevice
        guard (try? lsof.run()) != nil else { return [] }
        let output = String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        lsof.waitUntilExit()

        // Lines come as `p<pid>` followed by `n<cwd>` for each process.
        var pids: [pid_t] = []
        var current: pid_t?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") {
                current = pid_t(line.dropFirst())
            } else if line.hasPrefix("n"), let pid = current,
                      line.dropFirst() == serverDir || line.dropFirst() == serverDir.replacing("/private", with: "") {
                pids.append(pid)
            }
        }
        return pids
    }

    /// `/private/tmp/.wine-<uid>/server-<device>-<inode>`, where a prefix's wineserver works.
    static func wineserverDirectory(forPrefix prefix: String) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: prefix),
              let device = attributes[.systemNumber] as? Int,
              let inode = attributes[.systemFileNumber] as? UInt64 else { return nil }
        return "/private/tmp/.wine-\(getuid())/server-" + String(device, radix: 16) + "-" + String(inode, radix: 16)
    }

    /// Whether a wineserver is listening for the prefix. The socket exists only while one runs;
    /// the folder and its lock file stay behind afterwards.
    static func hasWineserverSocket(forPrefix prefix: String) -> Bool {
        guard let directory = wineserverDirectory(forPrefix: prefix) else { return false }
        return FileManager.default.fileExists(atPath: directory + "/socket")
    }

    /// Waits without holding a thread, so several engines can be asked at once.
    private static func stopWineserver(_ server: URL, prefix: String) async {
        let process = Process()
        process.executableURL = server
        process.arguments = ["-k"]
        process.environment = ["WINEPREFIX": prefix, "WINEDEBUG": "-all"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in continuation.resume() }
            if (try? process.run()) == nil {
                process.terminationHandler = nil
                continuation.resume()
            }
        }
    }
}
