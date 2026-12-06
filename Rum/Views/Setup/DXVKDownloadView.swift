//
//  DXVKDownloadView.swift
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

struct DXVKDownloadView: View {
    @State private var fractionProgress: Double = 0
    @State private var completedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var fetchFailed: Bool = false
    @State private var downloadError: String?
    @Binding var tarLocation: URL
    @Binding var path: [SetupStage]

    var body: some View {
        VStack {
            VStack {
                Text("Downloading DXVK")
                    .font(.title)
                    .fontWeight(.bold)
                Text("DirectX translation layer for macOS")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if fetchFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.red)
                        Text("Failed to fetch DXVK release info.")
                            .font(.subheadline)
                        if let downloadError {
                            Text(downloadError)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                } else {
                    VStack {
                        ProgressView(value: fractionProgress, total: 1)
                        HStack {
                            Text(String(
                                format: String(localized: "setup.rumwine.progress"),
                                formatBytes(bytes: completedBytes),
                                formatBytes(bytes: totalBytes)
                            ))
                            .font(.subheadline)
                            .monospacedDigit()
                            Spacer()
                        }
                    }
                    .padding(.horizontal)
                }
                Spacer()
            }
            Spacer()
        }
        .frame(width: 400, height: 200)
        .onAppear {
            Task {
                guard let asset = await RumWineInstaller.fetchLatestDXVKRelease(),
                      let url = asset.downloadURL else {
                    fetchFailed = true
                    return
                }

                do {
                    tarLocation = try await RumWineInstaller.downloadVerified(
                        from: url,
                        sha256: asset.sha256,
                        name: asset.name,
                        session: URLSession(configuration: .ephemeral)
                    ) { received, expected in
                        Task { @MainActor in
                            totalBytes = expected
                            completedBytes = received
                            fractionProgress = Double(received) / Double(expected)
                        }
                    }
                    path.append(.dxvkInstall)
                } catch {
                    downloadError = error.localizedDescription
                    fetchFailed = true
                }
            }
        }
    }

    func formatBytes(bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true
        return formatter.string(fromByteCount: bytes)
    }
}
