//
//  BottleView.swift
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

import SwiftUI
import RumKit

/// A bottle's own settings, opened from Settings. Running and pinning programs happens in the Library;
/// this is only for configuring the Windows environment they share.
struct BottleView: View {
    @ObservedObject var bottle: Bottle
    /// Where the back button returns to.
    var backTitle: LocalizedStringKey = "Back"
    let onBack: () -> Void

    @State private var sheet: BottleSheet?
    @State private var isStopping = false
    @State private var showsVolume = false

    private enum BottleSheet: String, Identifiable {
        case winetricks, programs, processes
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(EdgeInsets(top: 10, leading: LibrarySidebarMetrics.margin,
                                    bottom: 0, trailing: LibrarySidebarMetrics.margin))
            ConfigView(bottle: bottle)
                .scrollContentBackground(.hidden)
                .disabled(!bottle.isAvailable)
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .winetricks:
                WinetricksView(bottle: bottle)
            case .programs:
                BottleSheetContainer { path in
                    ProgramsView(bottle: bottle, path: path)
                        .navigationDestination(for: Program.self) { program in
                            ProgramView(program: program)
                        }
                }
            case .processes:
                BottleSheetContainer { _ in
                    RunningProcessesView(bottle: bottle)
                }
            }
        }
        .onChange(of: bottle.settings) { oldValue, newValue in
            guard oldValue != newValue else { return }
            BottleVM.shared.bottles = BottleVM.shared.bottles
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Label(backTitle, systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("Back")
            Divider()
                .frame(height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(bottle.settings.name)
                    .font(.headline)
                Text("\(bottle.settings.windowsVersion.pretty()) · \(bottle.settings.architecture.pretty())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("button.cDrive", systemImage: "internaldrive") { bottle.openCDrive() }
            Button("button.terminal", systemImage: "terminal") { bottle.openTerminal() }
            Button("button.winetricks", systemImage: "wrench.and.screwdriver") { sheet = .winetricks }
            Button("Volume", systemImage: VolumeControl.symbol(for: bottle.settings.volume)) { showsVolume.toggle() }
                .help("The volume of everything this bottle plays")
                .popover(isPresented: $showsVolume, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bottle Volume")
                            .font(.headline)
                        VolumeControl(volume: $bottle.settings.volume)
                            .frame(width: 240)
                        Text("Changes the sound of every program in this bottle, also while it plays.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding()
                    .frame(width: 272)
                }
            Button("Stop Bottle", systemImage: "xmark.octagon", role: .destructive, action: stopBottle)
                .disabled(isStopping)
                .help("Force stop everything running in this bottle, whichever Wine engine started it")
            Menu {
                Button("tab.programs", systemImage: "app.badge") { sheet = .programs }
                Button("Running Processes", systemImage: "list.bullet.rectangle") { sheet = .processes }
                Divider()
                Button("button.showInFinder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([bottle.url])
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .fixedSize()
            .help("More")
        }
        .labelStyle(.titleAndIcon)
        .disabled(!bottle.isAvailable)
    }

    private func stopBottle() {
        isStopping = true
        Task {
            // Stops servers from every engine first, so this works even if the bottle's engine is gone.
            do {
                try await Wine.killBottleAndWait(bottle: bottle)
            } catch {
                await Wine.stopAllWineservers(for: bottle)
            }
            isStopping = false
        }
    }
}

/// Wraps a sheet's content in its own navigation, with Done to close it.
private struct BottleSheetContainer<Content: View>: View {
    @ViewBuilder let content: (Binding<NavigationPath>) -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            content($path)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .frame(minWidth: 640, minHeight: 520)
    }
}

/// A volume slider applied live: Rum plays a running program's sound at it. Full volume is stored
/// as `nil`, which leaves the program's sound untouched.
struct VolumeControl: View {
    @Binding var volume: Double?
    /// Off where the mute button sits in a column of icons of its own (the library's details).
    var showsMuteButton = true
    @ObservedObject private var mixer = AudioVolumeMixer.shared

    static func symbol(for volume: Double?) -> String {
        switch volume ?? 1 {
        case 0: return "speaker.slash"
        case ..<0.34: return "speaker.wave.1"
        case ..<0.67: return "speaker.wave.2"
        default: return "speaker.wave.3"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if showsMuteButton {
                VolumeMuteButton(volume: $volume)
            }
            Slider(value: level, in: 0...1)
                .controlSize(.small)
            Text("\(Int(((volume ?? 1) * 100).rounded()))%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
            if mixer.permission == .denied, (volume ?? 1) < 1 {
                Button {
                    if let url = AudioCapturePermission.settingsURL { NSWorkspace.shared.open(url) }
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.borderless)
                .help("""
                    Rum needs System Audio Recording to change the volume. Click to open Privacy & \
                    Security, and turn Rum on under System Audio Recording Only.
                    """)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from System Settings, perhaps with the permission given.
            if mixer.permission == .denied { mixer.recheckPermission() }
        }
    }

    private var level: Binding<Double> {
        Binding {
            volume ?? 1
        } set: { newValue in
            volume = newValue >= 0.995 ? nil : newValue
            mixer.refresh()
        }
    }
}

/// Mutes, and brings back the volume from before.
struct VolumeMuteButton: View {
    @Binding var volume: Double?
    @State private var volumeBeforeMute = 1.0

    var body: some View {
        Button(action: toggle) {
            Image(systemName: VolumeControl.symbol(for: volume))
                .frame(width: 18)
        }
        .buttonStyle(.borderless)
        .help((volume ?? 1) == 0 ? "Unmute" : "Mute")
    }

    private func toggle() {
        if (volume ?? 1) == 0 {
            volume = volumeBeforeMute >= 0.995 ? nil : volumeBeforeMute
        } else {
            volumeBeforeMute = volume ?? 1
            volume = 0
        }
        AudioVolumeMixer.shared.refresh()
    }
}
