//
//  RumWineDownloadView.swift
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

struct RumWineDownloadView: View {
    @State private var fractionProgress: Double = 0
    @State private var completedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var downloadSpeed: Double = 0
    @State private var startTime: Date?
    @State private var fetchFailed: Bool = false
    @State private var downloadError: String?
    @Binding var tarLocation: URL
    @Binding var wineVersion: String
    @Binding var path: [SetupStage]
    var body: some View {
        VStack {
            VStack {
                Text("setup.rumwine.download")
                    .font(.title)
                    .fontWeight(.bold)
                Text("setup.rumwine.download.subtitle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if fetchFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.red)
                        Text("Failed to fetch Wine release info.")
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
                            HStack {
                                Text(String(format: String(localized: "setup.rumwine.progress"),
                                            formatBytes(bytes: completedBytes),
                                            formatBytes(bytes: totalBytes)))
                                + Text(String(" "))
                                + (shouldShowEstimate() ?
                                   Text(String(format: String(localized: "setup.rumwine.eta"),
                                               formatRemainingTime(remainingBytes: totalBytes - completedBytes)))
                                   : Text(String()))
                                Spacer()
                            }
                            .font(.subheadline)
                            .monospacedDigit()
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
                guard let release = await RumWineInstaller.fetchLatestRelease() else {
                    fetchFailed = true
                    return
                }

                wineVersion = release.version
                startTime = Date()
                do {
                    tarLocation = try await RumWineInstaller.downloadVerified(
                        release,
                        session: URLSession(configuration: .ephemeral)
                    ) { received, expected in
                        Task { @MainActor in updateProgress(received: received, expected: expected) }
                    }
                    proceed()
                } catch {
                    downloadError = error.localizedDescription
                    fetchFailed = true
                }
            }
        }
    }

    private func updateProgress(received: Int64, expected: Int64) {
        let elapsedTime = Date().timeIntervalSince(startTime ?? Date())
        if completedBytes > 0 {
            downloadSpeed = Double(completedBytes) / elapsedTime
        }
        totalBytes = expected
        completedBytes = received
        fractionProgress = Double(completedBytes) / Double(totalBytes)
    }

    func formatBytes(bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true
        return formatter.string(fromByteCount: bytes)
    }

    func shouldShowEstimate() -> Bool {
        let elapsedTime = Date().timeIntervalSince(startTime ?? Date())
        return Int(elapsedTime.rounded()) > 5 && completedBytes != 0
    }

    func formatRemainingTime(remainingBytes: Int64) -> String {
        let remainingTimeInSeconds = Double(remainingBytes) / downloadSpeed

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full
        if shouldShowEstimate() {
            return formatter.string(from: TimeInterval(remainingTimeInSeconds)) ?? ""
        } else {
            return ""
        }
    }

    func proceed() {
        path.append(.rumWineInstall)
    }
}
