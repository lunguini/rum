//
//  AudioVolumeTests.swift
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

import CoreAudio
import XCTest
@testable import RumKit

final class AudioVolumeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func bytes(_ strings: [String], argc: Int32) -> [UInt8] {
        var buffer = withUnsafeBytes(of: argc) { Array($0) }
        for string in strings { buffer += Array(string.utf8) + [0, 0] }
        return buffer
    }

    func testParsesWineCommandLineAndEnvironment() throws {
        // Wine writes the Windows command line over the arguments, so argc no longer matches.
        let parsed = try XCTUnwrap(ProcessArguments.parse(bytes([
            "/path/to/wine",
            #"C:\GOG Games\Heavy Hearts\player.exe"#,
            "HOME=/Users/someone",
            "WINEPREFIX=/Bottles/One",
            "lowercase=ignored"
        ], argc: 3)))
        XCTAssertEqual(parsed.arguments.first, #"C:\GOG Games\Heavy Hearts\player.exe"#)
        XCTAssertEqual(parsed.environment["WINEPREFIX"], "/Bottles/One")
        XCTAssertNil(parsed.environment["lowercase"])
    }

    func testProgramNameComesFromTheWindowsCommandLine() {
        XCTAssertEqual(WineAudioProcess.programName(fromFirstArgument: #"C:\Games\a.exe"#), "a.exe")
        XCTAssertEqual(WineAudioProcess.programName(fromFirstArgument: #"Z:\My Game\Play It.EXE"#), "Play It.EXE")
        XCTAssertEqual(WineAudioProcess.programName(fromFirstArgument: "start.exe"), "start.exe")
        XCTAssertNil(WineAudioProcess.programName(fromFirstArgument: "/usr/bin/wine"))
    }

    /// A game in Downloads, whose bottle was never opened in Rum, so `programs` is empty.
    func testVolumeReachesAProgramOutsideTheBottle() throws {
        let bottle = Bottle(bottleUrl: root.appending(path: "Bottle"))
        try FileManager.default.createDirectory(at: bottle.url, withIntermediateDirectories: true)
        let program = Program(url: root.appending(path: "Downloads/Game.exe"), bottle: bottle)
        let process = WineAudioProcess(audioObjectID: 1, pid: 1, prefix: bottle.url, programName: "Game.exe")
        XCTAssertTrue(bottle.programs.isEmpty)
        XCTAssertEqual([bottle].volume(for: process), 1)

        program.settings.volume = 0.25
        XCTAssertEqual([bottle].volume(for: process), 0.25)
        program.settings.volume = nil
        XCTAssertEqual([bottle].volume(for: process), 1)
    }

    func testVolumeIsTheBottlesTimesTheProgramsForItsOwnProcesses() throws {
        let bottle = Bottle(bottleUrl: root.appending(path: "Bottle"))
        try FileManager.default.createDirectory(at: bottle.url, withIntermediateDirectories: true)
        let exe = bottle.url.appending(path: "drive_c/Games/Game.exe")
        let program = Program(url: exe, bottle: bottle)
        bottle.programs = [program]
        bottle.settings.volume = 0.5
        program.settings.volume = 0.5

        func process(prefix: URL, name: String?) -> WineAudioProcess {
            WineAudioProcess(audioObjectID: 1, pid: 1, prefix: prefix, programName: name)
        }
        let bottles = [bottle]
        XCTAssertEqual(bottles.volume(for: process(prefix: bottle.url, name: "Game.exe")), 0.25)
        XCTAssertEqual(bottles.volume(for: process(prefix: bottle.url, name: "other.exe")), 0.5)
        XCTAssertEqual(bottles.volume(for: process(prefix: bottle.url, name: nil)), 0.5)
        // WINEPREFIX made into a URL once the folder exists ends in "/".
        let fromEnvironment = URL(fileURLWithPath: bottle.url.path(percentEncoded: false))
        XCTAssertTrue(fromEnvironment.path(percentEncoded: false).hasSuffix("/"))
        XCTAssertEqual(bottles.volume(for: process(prefix: fromEnvironment, name: nil)), 0.5)
        XCTAssertEqual(bottles.volume(for: process(prefix: root.appending(path: "Other"), name: nil)), 1)
    }

    func testAnotherObjectForTheSameProgramSharesItsVolume() throws {
        let bottle = Bottle(bottleUrl: root.appending(path: "Bottle"))
        try FileManager.default.createDirectory(at: bottle.url, withIntermediateDirectories: true)
        let exe = bottle.url.appending(path: "drive_c/Games/Game.exe")
        let listed = Program(url: exe, bottle: bottle)
        bottle.programs = [listed]
        // The library's details panel edits its own object.
        let inspected = Program(url: exe, bottle: bottle)
        inspected.settings.volume = 0.3
        XCTAssertEqual(listed.settings.volume, 0.3)
    }

    func testRenderAppliesVolumeAndMixesToMono() {
        let frames = 4
        var source: [Float32] = Array(repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            source[frame * 2] = 1
            source[frame * 2 + 1] = 0.5
        }
        let gain = UnsafeMutablePointer<Float32>.allocate(capacity: 2)
        defer { gain.deallocate() }

        func render(outputChannels: Int) -> [Float32] {
            gain[0] = 0.5
            gain[1] = 0.5
            var output = [Float32](repeating: 9, count: frames * outputChannels)
            source.withUnsafeMutableBytes { input in
                output.withUnsafeMutableBytes { out in
                    var inputList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: 2, mDataByteSize: UInt32(input.count), mData: input.baseAddress))
                    var outputList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: UInt32(outputChannels), mDataByteSize: UInt32(out.count),
                        mData: out.baseAddress))
                    ProcessVolumeTap.render(input: &inputList, output: &outputList, gain: gain)
                }
            }
            return output
        }

        XCTAssertEqual(render(outputChannels: 2), [0.5, 0.25, 0.5, 0.25, 0.5, 0.25, 0.5, 0.25])
        XCTAssertEqual(render(outputChannels: 1), [0.375, 0.375, 0.375, 0.375])
        // Channels past the tap's two are silent, not left as they were.
        XCTAssertEqual(Array(render(outputChannels: 3).prefix(3)), [0.5, 0.25, 0])
    }
}
