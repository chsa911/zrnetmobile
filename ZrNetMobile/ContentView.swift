import SwiftUI

struct ContentView: View {
    @StateObject private var vm = ContentViewModel()

    var body: some View {
        NavigationStack {
            Form {
                Section("Input") {
                    TextField("Barcode", text: $vm.barcode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)

                    TextField("Pages (optional)", text: $vm.pagesText)
                        .keyboardType(.numberPad)

                    Picker("Reading status", selection: $vm.readingChoice) {
                        ForEach(ReadingStatusChoice.allCases) { c in
                            Text(c.label).tag(c)
                        }
                    }

                    Toggle("Top book", isOn: $vm.topBook)

                    Button("Save offline") {
                        vm.saveOffline()
                    }
                }

                Section {
                    HStack {
                        Text("Queued changes")
                        Spacer()
                        Text("\(vm.queuedCount)/50")
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { await vm.syncNow() }
                    } label: {
                        if vm.isSyncing {
                            HStack {
                                ProgressView()
                                Text("Syncing…")
                            }
                        } else {
                            Text("Sync now")
                        }
                    }
                    .disabled(vm.isSyncing || vm.queuedCount == 0)
                }

                Section("Last entered (max 5)") {
                    if vm.recent.isEmpty {
                        Text("No entries yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(vm.recent) { r in
                            HStack {
                                Text(r.barcode)
                                    .font(.system(.body, design: .monospaced))
                                Spacer()
                                if let rs = r.readingStatus {
                                    Text(rs)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("ZrNet Mobile")
        }
        .onAppear { vm.onAppear() }
        .alert("Info", isPresented: $vm.showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.alertMessage ?? "")
        }
    }
}
