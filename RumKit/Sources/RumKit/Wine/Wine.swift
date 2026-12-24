//
//  Wine.swift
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
import os.log

// swiftlint:disable:next type_body_length
public class Wine {
    /// URL to the installed `DXVK` folder
    static let dxvkFolder: URL = RumWineInstaller.libraryFolder.appending(path: "DXVK")
    /// Upper bound on the retained tail of program output used for launch-failure detection.
    static let failureDetectionTailByteLimit = 16 * 1024
    /// Path to the `wine` binary (Wine 11+ uses a unified binary; fall back to wine64 for older builds)
    public static var wineBinary: URL {
        RumWineInstaller.activeWineExecutable()
    }

    /// The executable selected by a bottle, falling back to the global default for command
    /// previews that cannot surface a throwing resolution error.
    public static func wineBinary(for bottle: Bottle) -> URL {
        (try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID))?.wineBinaryURL ?? wineBinary
    }
    /// Parth to the `wineserver` binary
    private static var wineserverBinary: URL {
        RumWineInstaller.activeWineserverExecutable()
    }

    /// Run a process on a executable file given by the `executableURL`
    private static func runProcess(
        name: String? = nil, args: [String], environment: [String: String], executableURL: URL, directory: URL? = nil,
        fileHandle: FileHandle?
    ) throws -> AsyncStream<ProcessOutput> {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = args
        process.currentDirectoryURL = directory ?? executableURL.deletingLastPathComponent()
        process.environment = environment
        process.qualityOfService = .userInitiated

        return try process.runStream(
            name: name ?? args.joined(separator: " "), fileHandle: fileHandle
        )
    }

    /// Run a `wine` process with the given arguments and environment variables returning a stream of output
    static func runWineProcess(
        name: String? = nil, args: [String], environment: [String: String] = [:],
        directory: URL? = nil, fileHandle: FileHandle?, engine: WineEngine? = nil
    ) throws -> AsyncStream<ProcessOutput> {
        return try runProcess(
            name: name, args: args, environment: environment, executableURL: engine?.wineBinaryURL ?? wineBinary,
            directory: directory, fileHandle: fileHandle
        )
    }

    /// Run a `wineserver` process with the given arguments and environment variables returning a stream of output
    private static func runWineserverProcess(
        name: String? = nil, args: [String], environment: [String: String] = [:],
        fileHandle: FileHandle?, engine: WineEngine? = nil
    ) throws -> AsyncStream<ProcessOutput> {
        return try runProcess(
            name: name, args: args, environment: environment,
            executableURL: engine?.wineserverBinaryURL ?? wineserverBinary,
            fileHandle: fileHandle
        )
    }

    /// Run a `wine` process with the given arguments and environment variables returning a stream of output
    public static func runWineProcess(
        name: String? = nil, args: [String], bottle: Bottle, environment: [String: String] = [:]
    ) throws -> AsyncStream<ProcessOutput> {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        let fileHandle = try makeFileHandle()
        fileHandle.writeApplicaitonInfo()
        fileHandle.writeInfo(for: bottle)

        return try runWineProcess(
            name: name, args: args,
            environment: constructWineEnvironment(for: bottle, environment: environment, engine: engine),
            fileHandle: fileHandle,
            engine: engine
        )
    }

    /// Run a `wineserver` process with the given arguments and environment variables returning a stream of output
    public static func runWineserverProcess(
        name: String? = nil, args: [String], bottle: Bottle, environment: [String: String] = [:]
    ) throws -> AsyncStream<ProcessOutput> {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        let fileHandle = try makeFileHandle()
        fileHandle.writeApplicaitonInfo()
        fileHandle.writeInfo(for: bottle)

        return try runWineserverProcess(
            name: name, args: args,
            environment: constructWineServerEnvironment(for: bottle, environment: environment, engine: engine),
            fileHandle: fileHandle,
            engine: engine
        )
    }

    /// Execute a `wine start /unix {url}` command returning the output result
    public static func runProgram(
        at url: URL, args: [String] = [], bottle: Bottle, environment: [String: String] = [:],
        graphicsBackend: GraphicsBackend? = nil,
        onDownload: (@Sendable (_ received: Int64, _ expected: Int64) -> Void)? = nil,
        onDirectPlayMissing: (@Sendable (_ reason: String) -> Void)? = nil,
        onStarted: (@Sendable () -> Void)? = nil
    ) async throws {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        await pinResolvedEngineIfNeeded(for: bottle, engine: engine)
        // The bottle keeps its own renderer installed; a program's own choice is layered on top.
        let bottleBackend = bottle.settings.graphicsBackend
        let backend = graphicsBackend ?? bottleBackend
        try validateGraphicsBackend(backend, for: bottle, engine: engine)
        let placement = try programRendererPlacement(for: backend, bottle: bottle, programURL: url, engine: engine)
        // Before the bottle is locked, as the first game that needs it waits for a download.
        let directPlay = await directPlaySupport(forProgramAt: url, bottle: bottle, onProgress: onDownload)
        if let problem = directPlay.problem { onDirectPlayMissing?(problem) }
        let launchEnvironment = programLaunchEnvironment(
            for: bottle, engine: engine, backend: backend, placement: placement, directPlay: directPlay,
            environment: RumWineInstaller.vulkanEnvironment(forProgramAt: url, engine: engine)
                .merging(environment) { $1 }
        )
        try await prepareLaunchResources(
            bottlePath: bottle.url.path(percentEncoded: false),
            backend: bottleBackend,
            engineID: engine.id,
            initialize: {
                try RendererStateStore.validateCurrentState(for: bottle, engine: engine)
                // Wine may refresh a prefix the first time an engine is used. Do that while the
                // renderer lock is held, before touching renderer DLLs: wineboot can repopulate
                // system32 and would otherwise undo the renderer preparation below. The marker
                // keeps this to engine changes instead of every cold launch.
                if WinePrefixStateStore.needsInitialization(for: bottle, engine: engine) {
                    try await initializePrefix(for: bottle, engine: engine)
                    // A failed write only costs a redundant wineboot on the next launch.
                    try? WinePrefixStateStore.recordInitialization(for: bottle, engine: engine)
                }
            },
            prepare: { try prepareGraphicsBackend(bottleBackend, for: bottle, engine: engine) }
        )
        // Outside `prepare`, which only runs for the first program in a bottle: the OpenGL choice
        // can change while something else (a launcher, say) keeps the bottle running.
        try await prepareRuntimes(for: bottle, engine: engine, bottleBackend: bottleBackend,
                                  directPlay: directPlay.files)
        let folder = url.deletingLastPathComponent()
        try await acquireProgramFolder(folder, placement: placement, backend: backend,
                                       bottle: bottle, bottleBackend: bottleBackend)

        do {
            let logFile = try makeProgramLog(for: bottle, backend: backend, directPlay: directPlay)
            let result = try await collectProgramOutput(context: ProgramOutputContext(
                url: url, args: args, bottle: bottle, environment: launchEnvironment,
                engine: engine, logFile: logFile, onStarted: onStarted
            ))

            if let failure = WineLaunchFailure.failureToReport(
                detectedFailure: openGLFailure(result.failure, bottle: bottle, engine: engine),
                terminationStatus: result.terminationStatus,
                runtime: result.runtime,
                logURL: logFile.url
            ) {
                throw failure
            }
        } catch {
            await releaseLaunch(folder: folder, bottle: bottle, backend: bottleBackend, directPlay: directPlay)
            throw error
        }
        await releaseLaunch(folder: folder, bottle: bottle, backend: bottleBackend, directPlay: directPlay)
    }

    /// Acquire the bottle renderer lock while Wine refreshes the prefix and renderer files are
    /// prepared. Kept injectable so ordering and release-on-failure remain testable without Wine.
    static func prepareLaunchResources(
        bottlePath: String,
        backend: GraphicsBackend,
        engineID: String = "",
        initialize: () async throws -> Void,
        prepare: () throws -> Void
    ) async throws {
        let needsPreparation = try await RendererExecutionCoordinator.shared.acquire(
            bottlePath: bottlePath,
            backend: backend,
            engineID: engineID
        )
        guard needsPreparation else { return }
        do {
            try await initialize()
            try prepare()
            await RendererExecutionCoordinator.shared.prepared(bottlePath: bottlePath)
        } catch {
            await RendererExecutionCoordinator.shared.release(
                bottlePath: bottlePath,
                backend: backend
            )
            throw error
        }
    }

    static func runProgramArguments(for url: URL, args: [String]) -> [String] {
        ["start", "/wait", "/unix", url.path(percentEncoded: false)] + args
    }

    static func runProgramDirectory(for url: URL) -> URL {
        url.deletingLastPathComponent()
    }

    /// Run a `wineserver` command with the given arguments and return the output result
    private static func runWineserver(_ args: [String], bottle: Bottle) async throws -> String {
        let engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        var result: [ProcessOutput] = []

        for await output in try runWineserverProcess(
            name: nil,
            args: args,
            environment: constructWineServerEnvironment(for: bottle, engine: engine),
            fileHandle: nil,
            engine: engine
        ) {
            result.append(output)
        }

        return result.compactMap { output -> String? in
            switch output {
            case .started, .terminated:
                return nil
            case .message(let message), .error(let message):
                return message
            }
        }.joined()
    }

    @discardableResult
    /// Run a `wine` command with the given arguments and return the output result
    public static func runWine(
        _ args: [String], bottle: Bottle?, environment: [String: String] = [:]
    ) async throws -> String {
        var result: [String] = []
        var terminationStatus: Int32 = 0
        let startTime = Date()
        let logFile = try makeLogFile()
        let fileHandle = logFile.fileHandle
        fileHandle.writeApplicaitonInfo()
        var environment = environment
        var engine: WineEngine?

        if let bottle = bottle {
            engine = try RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
            fileHandle.writeInfo(for: bottle)
            environment = constructWineEnvironment(for: bottle, environment: environment, engine: engine)
        }

        for await output in try runWineProcess(
            args: args,
            environment: environment,
            fileHandle: fileHandle,
            engine: engine
        ) {
            switch output {
            case .started:
                break
            case .terminated(let processOutput):
                terminationStatus = processOutput.terminationStatus
            case .message(let message), .error(let message):
                result.append(message)
            }
        }

        let output = result.joined()
        if let failure = WineLaunchFailure.failureToReport(
            detectedFailure: WineLaunchFailure.detect(in: output, logURL: logFile.url),
            terminationStatus: terminationStatus,
            runtime: Date().timeIntervalSince(startTime),
            logURL: logFile.url
        ) {
            throw failure
        }
        return output
    }

    public static func wineVersion() async throws -> String {
        let output = try await runWine(["--version"], bottle: nil)
        return parseWineVersion(from: output)
    }

    public static func wineVersion(bottle: Bottle) async throws -> String {
        let output = try await runWine(["--version"], bottle: bottle)
        return parseWineVersion(from: output)
    }

    /// Extract a dotted numeric version from `wine --version` output.
    ///
    /// Gcenx builds print `wine-X.Y`, but CrossOver and staging builds print other
    /// prefixes/suffixes (e.g. `wine-9.0 (Staging)`, `CrossOver-wine-...`), so we pull out the
    /// first dotted numeric run instead of stripping a fixed `wine-` prefix. If nothing matches we
    /// return the trimmed raw output, letting downstream version parsing fail the same way it does
    /// today rather than silently mis-parsing.
    static func parseWineVersion(from rawOutput: String) -> String {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "[0-9]+(\\.[0-9]+)+", options: .regularExpression) {
            return String(trimmed[range])
        }
        return trimmed
    }

    @discardableResult
    public static func runBatchFile(url: URL, bottle: Bottle) async throws -> String {
        return try await runWine(["cmd", "/c", url.path(percentEncoded: false)], bottle: bottle)
    }

    public static func killBottle(bottle: Bottle) throws {
        Task.detached(priority: .userInitiated) {
            try await killBottleAndWait(bottle: bottle)
        }
    }

    public static func killBottleAndWait(bottle: Bottle) async throws {
        // A server left by a previously selected engine won't answer this engine's wineserver.
        await stopAllWineservers(for: bottle)
        // Nothing runs in a bottle without its wineserver.
        guard hasWineserverSocket(forPrefix: bottle.url.path(percentEncoded: false)) else { return }
        _ = try await runWineserver(["-k"], bottle: bottle)
        _ = try await runWineserver(["-w"], bottle: bottle)
    }

    /// Construct an environment merging the bottle values with the given values
    static func constructWineEnvironment(
        for bottle: Bottle,
        environment: [String: String] = [:],
        engine: WineEngine? = nil,
        graphicsBackend: GraphicsBackend? = nil
    ) -> [String: String] {
        var result: [String: String] = [
            "WINEPREFIX": bottle.url.path,
            // `+msgbox` logs the text of the program's error dialogs, which is often the only
            // place it says why it failed (an OpenGL version it couldn't get, for example).
            "WINEDEBUG": "fixme-all,+msgbox",
            "GST_DEBUG": "1"
        ]
        var settings = bottle.settings
        if let graphicsBackend {
            settings.graphicsBackend = graphicsBackend
        }
        settings.environmentVariables(wineEnv: &result)
        let resolvedEngine = engine ?? (try? RumWineInstaller.wineEngine(for: settings.wineEngineID))
        result.merge(
            RumWineInstaller.graphicsEnvironment(
                for: settings.graphicsBackend,
                engineID: resolvedEngine?.id
            ),
            uniquingKeysWith: { _, newValue in newValue }
        )
        result.merge(environment, uniquingKeysWith: { $1 })
        applyOpenGLEnvironment(to: &result, settings: settings, engine: resolvedEngine)
        return result
    }

    /// Construct an environment merging the bottle values with the given values
    private static func constructWineServerEnvironment(
        for bottle: Bottle,
        environment: [String: String] = [:],
        engine: WineEngine? = nil
    ) -> [String: String] {
        var result: [String: String] = [
            "WINEPREFIX": bottle.url.path,
            "WINEDEBUG": "fixme-all",
            "GST_DEBUG": "1"
        ]
        let resolvedEngine = engine ?? (try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID))
        result.merge(
            RumWineInstaller.graphicsEnvironment(
                for: .wineD3D,
                engineID: resolvedEngine?.id
            ),
            uniquingKeysWith: { _, newValue in newValue }
        )
        guard !environment.isEmpty else { return result }
        result.merge(environment, uniquingKeysWith: { $1 })
        return result
    }
}
