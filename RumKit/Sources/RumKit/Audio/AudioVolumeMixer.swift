//
//  AudioVolumeMixer.swift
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

/// Keeps every Wine process that plays sound at the volume its bottle and program ask for, while it
/// runs. Processes at full volume are left alone: only the others are tapped (`ProcessVolumeTap`).
@MainActor
public final class AudioVolumeMixer: ObservableObject {
    public static let shared = AudioVolumeMixer()

    /// The volume (0–1) a process should play at.
    public typealias VolumeProvider = @MainActor (WineAudioProcess) -> Float

    @Published public private(set) var permission: AudioCapturePermission = .unknown

    private var provider: VolumeProvider?
    private var taps: [AudioObjectID: ProcessVolumeTap] = [:]
    private var isListening = false
    private var isRequestingPermission = false
    /// macOS said no to this run's request. It answers "not asked yet" again afterwards, so
    /// without this every refresh would ask again.
    private var wasRefused = false

    private init() {}

    public func start(volume provider: @escaping VolumeProvider) {
        self.provider = provider
        permission = AudioCapturePermission.current
        listen()
        refresh()
    }

    /// Applies the volumes again: call when one changes. Cheap enough to call while a slider moves.
    public func refresh() {
        guard let provider else { return }
        var wanted: [AudioObjectID: Float] = [:]
        for process in WineAudioProcess.current() {
            let volume = min(max(provider(process), 0), 1)
            if volume < 0.999 { wanted[process.audioObjectID] = volume }
        }
        for (id, tap) in taps where wanted[id] == nil {
            tap.stop()
            taps[id] = nil
        }
        guard !wanted.isEmpty else { return }
        guard hasPermission() else { return }
        for (id, volume) in wanted {
            if let tap = taps[id] {
                tap.setVolume(volume)
                continue
            }
            do {
                taps[id] = try ProcessVolumeTap(processObjectID: id, volume: volume)
                Logger.wineKit.notice("Volume: playing audio process \(id) at \(volume)")
            } catch {
                Logger.wineKit.error(
                    "Volume: could not tap audio process \(id): \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    /// Whether taps may be made now. Asks macOS the first time; a tap without the permission
    /// records silence and still mutes the process, so nothing is tapped until it's granted.
    private func hasPermission() -> Bool {
        var current = AudioCapturePermission.current
        if current == .unknown && wasRefused { current = .denied }
        if permission != current { permission = current }
        guard current == .unknown else { return current == .granted }
        if !isRequestingPermission {
            isRequestingPermission = true
            Logger.wineKit.notice("Volume: asking for the audio recording permission")
            AudioCapturePermission.request { granted in
                Task { @MainActor in
                    let mixer = AudioVolumeMixer.shared
                    mixer.isRequestingPermission = false
                    mixer.wasRefused = !granted
                    mixer.permission = granted ? .granted : .denied
                    let answer = granted ? "granted" : "refused"
                    Logger.wineKit.notice("Volume: audio recording permission \(answer, privacy: .public)")
                    if granted { mixer.refresh() }
                }
            }
        }
        return false
    }

    /// Checks again after the person changed the setting in System Settings.
    public func recheckPermission() {
        wasRefused = false
        refresh()
    }

    /// Processes start and stop playing sound, and the output device changes (headphones, AirPlay):
    /// taps play to the device that was the default when they were made, so they're made again.
    private func listen() {
        guard !isListening else { return }
        isListening = true
        var processes = CoreAudioObject.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(CoreAudioObject.system.id, &processes, .main) { _, _ in
            MainActor.assumeIsolated { AudioVolumeMixer.shared.refresh() }
        }
        var output = CoreAudioObject.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(CoreAudioObject.system.id, &output, .main) { _, _ in
            MainActor.assumeIsolated {
                let mixer = AudioVolumeMixer.shared
                mixer.taps.values.forEach { $0.stop() }
                mixer.taps.removeAll()
                mixer.refresh()
            }
        }
    }
}
