//
//  RunningProcessView.swift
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

struct BottleProcess: Identifiable {
    var id = UUID()
    var pid: String
    var procName: String
}

struct RunningProcessesView: View {
    @ObservedObject var bottle: Bottle

    @State private var processes = [BottleProcess]()
    @State private var processSortOrder = [KeyPathComparator(\BottleProcess.pid)]
    @State private var selectedProcess: BottleProcess.ID?

    var body: some View {
        ZStack {
            if !processes.isEmpty {
                VStack {
                    Table(processes, selection: $selectedProcess, sortOrder: $processSortOrder) {
                        TableColumn("process.table.pid", value: \.pid)
                        TableColumn("process.table.executable", value: \.procName)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    HStack {
                        Spacer()
                        Button("process.table.refresh") {
                            Task.detached(priority: .userInitiated) {
                                await fetchProcesses()
                            }
                        }
                        Button("process.table.kill") {
                            Task.detached(priority: .userInitiated) {
                                await killProcess()
                            }
                        }
                    }
                    .padding()
                }
            } else {
                HStack(alignment: .center) {
                    Spacer()
                    VStack(alignment: .center) {
                        ProgressView()
                            .padding()
                        Text("process.table.loading")
                    }
                    Spacer()
                }
            }
        }
        .onAppear {
            Task.detached(priority: .userInitiated) {
                await fetchProcesses()
            }
        }
    }

    func fetchProcesses() async {
        do {
            processes = try await Wine.processes(in: bottle).map { BottleProcess(pid: $0.pid, procName: $0.name) }
        } catch {
            print("Error running tasklist.exe: \(error)")
            processes = []
        }
    }

    func killProcess() async {
        if let thisProcess = processes.first(where: { $0.id == selectedProcess }) {
            do {
                try await Wine.runWine(["taskkill.exe", "/PID", thisProcess.pid, "/F"], bottle: bottle)
                try await Task.sleep(nanoseconds: 2000)
            } catch {
                print("Error running taskkill.exe: \(error)")
            }
            await fetchProcesses()
        }
    }
}
