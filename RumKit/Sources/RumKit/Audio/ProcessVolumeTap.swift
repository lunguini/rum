//
//  ProcessVolumeTap.swift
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
import Foundation
import os.log

enum ProcessVolumeTapError: Error {
    case coreAudio(String, OSStatus)
    case noOutputDevice
}

/// Plays one process's sound at a volume. A Core Audio process tap captures the process's output
/// and mutes it; a private aggregate device made of that tap and the default output device plays
/// the captured sound with the volume applied. When Rum quits, macOS removes both, and the
/// process is heard at its own volume again.
final class ProcessVolumeTap: @unchecked Sendable {
    let processObjectID: AudioObjectID
    let outputDeviceUID: String

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    /// [0]: the volume asked for, [1]: the volume last applied. Written by `setVolume`, read on
    /// Core Audio's thread; a Float32 store is a single write, and a stale read lasts one buffer.
    private let gain = UnsafeMutablePointer<Float32>.allocate(capacity: 2)
    private let queue = DispatchQueue(label: "com.lunguini.rum.volume", qos: .userInteractive)

    init(processObjectID: AudioObjectID, volume: Float) throws {
        self.processObjectID = processObjectID
        gain[0] = volume
        gain[1] = volume
        let output = CoreAudioObject(id: CoreAudioObject.system.value(kAudioHardwarePropertyDefaultOutputDevice)
            ?? AudioObjectID(kAudioObjectUnknown))
        guard output.id != kAudioObjectUnknown, let uid = output.string(kAudioDevicePropertyDeviceUID) else {
            gain.deallocate()
            throw ProcessVolumeTapError.noOutputDevice
        }
        outputDeviceUID = uid
        do {
            try start()
        } catch {
            stop()
            gain.deallocate()
            throw error
        }
    }

    deinit {
        stop()
        gain.deallocate()
    }

    func setVolume(_ volume: Float) {
        gain[0] = min(max(volume, 0), 1)
    }

    private func start() throws {
        let description = CATapDescription(stereoMixdownOfProcesses: [processObjectID])
        description.uuid = UUID()
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        description.name = "Rum volume"
        try check("AudioHardwareCreateProcessTap", AudioHardwareCreateProcessTap(description, &tapID))

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Rum volume",
            kAudioAggregateDeviceUIDKey: "com.lunguini.rum.volume.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputDeviceUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString
            ]]
        ]
        try check("AudioHardwareCreateAggregateDevice",
                  AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))

        let gain = self.gain
        try check("AudioDeviceCreateIOProcIDWithBlock",
                  AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, input, _, output, _ in
            Self.render(input: input, output: output, gain: gain)
        })
        try check("AudioDeviceStart", AudioDeviceStart(aggregateID, ioProcID))
    }

    func stop() {
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func check(_ call: String, _ status: OSStatus) throws {
        guard status == noErr else { throw ProcessVolumeTapError.coreAudio(call, status) }
    }

    /// Copies the tap's stereo Float32 sound to the output's channels with the volume, ramping from
    /// the last volume over the buffer so a change doesn't click. Mono output gets both channels.
    static func render(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>,
        gain: UnsafeMutablePointer<Float32>
    ) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard let source = inputs.first, let sourceData = source.mData else { return }
        let sourceChannels = max(Int(source.mNumberChannels), 1)
        let sourceSamples = sourceData.assumingMemoryBound(to: Float32.self)
        let sourceFrames = Int(source.mDataByteSize) / (MemoryLayout<Float32>.size * sourceChannels)

        let target = gain[0], start = gain[1]
        gain[1] = target
        let totalOutputChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        var firstChannel = 0
        for buffer in outputs {
            let channels = Int(buffer.mNumberChannels)
            defer { firstChannel += channels }
            guard channels > 0, let data = buffer.mData else { continue }
            let samples = data.assumingMemoryBound(to: Float32.self)
            let frames = min(sourceFrames, Int(buffer.mDataByteSize) / (MemoryLayout<Float32>.size * channels))
            guard frames > 0 else { continue }
            let step = (target - start) / Float32(frames)
            for frame in 0..<frames {
                let volume = start + step * Float32(frame)
                let sourceFrame = UnsafeBufferPointer(start: sourceSamples + frame * sourceChannels,
                                                      count: sourceChannels)
                for channel in 0..<channels {
                    guard let value = sample(sourceFrame, outputChannel: firstChannel + channel,
                                             of: totalOutputChannels) else { continue }
                    samples[frame * channels + channel] = value * volume
                }
            }
        }
    }

    /// The sample for an output channel: both channels mixed for mono output, the same channel
    /// otherwise, and nothing for channels past the tap's.
    private static func sample(
        _ frame: UnsafeBufferPointer<Float32>, outputChannel: Int, of outputChannels: Int
    ) -> Float32? {
        if outputChannels == 1 { return frame.reduce(0, +) / Float32(frame.count) }
        return outputChannel < frame.count ? frame[outputChannel] : nil
    }
}
