//
//  GraphicsSettingsView.swift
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

struct GraphicsSettingsView: View {
    @ObservedObject var bottle: Bottle
    @Binding var isExpanded: Bool
    @State private var availability: [GraphicsBackendAvailability] = []
    @State private var capabilities: WineGraphicsCapabilities?
    @State private var rendererFallbackMessage: String?
    @State private var showingWineManager = false

    var body: some View {
        Section("Graphics", isExpanded: $isExpanded) {
            Picker("Renderer", selection: $bottle.settings.graphicsBackend) {
                ForEach(selectableBackends) { option in
                    Text(option.backend.displayName)
                        .tag(option.backend)
                }
            }
            Text(bottle.settings.graphicsBackend.supportedDirectXVersions)
                .font(.caption)
                .foregroundStyle(.secondary)

            if bottle.settings.graphicsBackend == .wineD3D,
               let rendererFallbackMessage {
                Label(rendererFallbackMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let selected = availability.first(where: { $0.backend == bottle.settings.graphicsBackend }),
               !selected.isAvailable,
               let reason = selected.reason {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if bottle.settings.graphicsBackend == .dxmt,
               availability.first(where: { $0.backend == .dxmt })?.isAvailable == false,
               capabilities?.macDriverExportsRequiredAPI == true {
                Button {
                    showingWineManager = true
                } label: {
                    Label("Install DXMT runtime…", systemImage: "arrow.down.circle")
                }
                .font(.caption)
            }
            ForEach(availability.filter {
                !$0.isAvailable && $0.backend != bottle.settings.graphicsBackend
            }) { option in
                Text("\(option.backend.displayName): \(option.reason ?? "Unavailable")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if bottle.settings.graphicsBackend == .dxvk {
                Toggle(isOn: $bottle.settings.dxvkAsync) {
                    Text("config.dxvk.async")
                }

                Picker("config.dxvkHud", selection: $bottle.settings.dxvkHud) {
                    Text("config.dxvkHud.full").tag(DXVKHUD.full)
                    Text("config.dxvkHud.partial").tag(DXVKHUD.partial)
                    Text("config.dxvkHud.fps").tag(DXVKHUD.fps)
                    Text("config.dxvkHud.off").tag(DXVKHUD.off)
                }

                Picker(selection: $bottle.settings.dxvkFrameRate) {
                    Text("config.dxvkFrameRate.unlimited").tag(0)
                    ForEach([30, 60, 90, 120, 144, 240], id: \.self) { fps in
                        Text("\(fps) FPS").tag(fps)
                    }
                } label: {
                    Text("config.dxvkFrameRate")
                    Text("config.dxvkFrameRate.info")
                }
            }

            OpenGLRendererRows(bottle: bottle)
        }
        .onAppear(perform: loadAvailability)
        .onChange(of: bottle.settings.wineEngineID) { _, _ in
            loadAvailability()
        }
        .onChange(of: bottle.settings.architecture) { _, _ in
            loadAvailability()
        }
        .sheet(isPresented: $showingWineManager, onDismiss: loadAvailability) {
            WineManagerView()
        }
    }

    private var selectableBackends: [GraphicsBackendAvailability] {
        guard !availability.isEmpty else {
            return [GraphicsBackendAvailability(backend: bottle.settings.graphicsBackend, isAvailable: true)]
        }
        return availability.filter {
            $0.isAvailable || $0.backend == bottle.settings.graphicsBackend
        }
    }

    private func loadAvailability() {
        let resolvedCapabilities = RumWineInstaller.wineGraphicsCapabilities(
            for: bottle.settings.wineEngineID
        )
        capabilities = resolvedCapabilities
        availability = RumWineInstaller.graphicsBackendAvailability(
            for: bottle.settings.architecture,
            engineID: bottle.settings.wineEngineID
        )
        let resolution = GraphicsBackendSelectionResolver.resolve(
            current: bottle.settings.graphicsBackend,
            architecture: bottle.settings.architecture,
            capabilities: resolvedCapabilities,
            dxvkInstalled: RumWineInstaller.isDXVKInstalled(for: bottle.settings.architecture)
        )
        guard resolution.didFallback else {
            rendererFallbackMessage = nil
            return
        }
        bottle.settings.graphicsBackend = resolution.backend
        let reason = resolution.reason
            ?? String(localized: "The selected engine is incompatible with the previous renderer.",
                comment: "Why the renderer was switched to WineD3D")
        rendererFallbackMessage = String(localized: "Renderer changed to WineD3D: \(reason)")
    }
}

/// The bottle's OpenGL choice. Picking WineMetalGL installs it when it's missing, so a game that
/// needs OpenGL 3.3 or newer takes one click.
struct OpenGLRendererRows: View {
    @ObservedObject var bottle: Bottle
    @State private var availability = OpenGLRendererAvailability(renderer: .wineMetalGL, isAvailable: true)
    @State private var installedVersion: String?
    @State private var installing = false
    @State private var errorMessage: String?
    @State private var confirmingUpdate = false

    var body: some View {
        Picker("OpenGL", selection: selection) {
            ForEach(selectableRenderers) { renderer in
                Text(renderer.displayName).tag(renderer)
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: bottle.settings.wineEngineID) { _, _ in refresh() }
        .alert("Could not install WineMetalGL", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        Text(bottle.settings.openGLRenderer.supportedOpenGLVersions)
            .font(.caption)
            .foregroundStyle(.secondary)

        if bottle.settings.openGLRenderer == .wineMetalGL {
            wineMetalGLStatus
        } else if !availability.isAvailable, let reason = availability.reason {
            Text("WineMetalGL: \(reason)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var wineMetalGLStatus: some View {
        if !availability.isAvailable {
            Label(
                "Using Apple OpenGL: \(availability.reason ?? String(localized: "WineMetalGL is unavailable."))",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(.orange)
        } else if installing {
            ProgressView("Installing WineMetalGL…")
                .controlSize(.small)
        } else if installedVersion == nil {
            HStack {
                Label("WineMetalGL isn't installed; Apple OpenGL is used until it is.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Button("Install") { install() }
            }
            .font(.caption)
        } else if RumWineInstaller.isWineMetalGLUpdateAvailable() {
            HStack {
                Text("""
                    WineMetalGL \(installedVersion ?? "") is installed; \
                    \(RumWineInstaller.wineMetalGLRelease.version) is available.
                    """)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Update") { confirmingUpdate = true }
            }
            .font(.caption)
            .confirmationDialog(
                "Update WineMetalGL?", isPresented: $confirmingUpdate, titleVisibility: .visible
            ) {
                Button("Stop Bottles and Update") { install() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(wineMetalGLStopWarning)
            }
        }
    }

    /// WineMetalGL stays listed while it's selected, so the reason it isn't used can be shown.
    private var selectableRenderers: [OpenGLRenderer] {
        OpenGLRenderer.allCases.filter {
            $0 == .apple || availability.isAvailable || $0 == bottle.settings.openGLRenderer
        }
    }

    private var selection: Binding<OpenGLRenderer> {
        Binding(
            get: { bottle.settings.openGLRenderer },
            set: { renderer in
                bottle.settings.openGLRenderer = renderer
                if renderer == .wineMetalGL, availability.isAvailable, installedVersion == nil {
                    install()
                }
            }
        )
    }

    private func refresh() {
        let engine = try? RumWineInstaller.wineEngine(for: bottle.settings.wineEngineID)
        availability = RumWineInstaller.openGLRendererAvailability(.wineMetalGL, engine: engine)
        installedVersion = RumWineInstaller.installedWineMetalGLVersion()
    }

    private func install() {
        guard !installing else { return }
        installing = true
        let isUpdate = installedVersion != nil
        Task { @MainActor in
            do {
                // Running programs have the old DLLs loaded; a first install has nothing to stop.
                if isUpdate { await RumApp.killBottlesAndWait() }
                try await RumWineInstaller.downloadAndInstallWineMetalGL()
            } catch {
                errorMessage = error.localizedDescription
            }
            installing = false
            refresh()
        }
    }
}

/// Updating or removing WineMetalGL replaces files that running programs have loaded.
var wineMetalGLStopWarning: String {
    String(localized: "Everything running in your bottles is stopped first, so save your games before continuing.")
}
