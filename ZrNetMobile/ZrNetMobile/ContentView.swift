import SwiftUI

struct ContentView: View {
    @StateObject private var vm = ContentViewModel()

    private enum Field: Hashable { case barcode, pages }
    @FocusState private var focusedField: Field?

    private var isFinished: Binding<Bool> {
        Binding(
            get: { vm.readingStatus == .finished },
            set: { vm.readingStatus = $0 ? .finished : .abandoned }
        )
    }

    private func statusColor(_ rs: String) -> Color {
        switch rs {
        case "finished":
            return .blue
        case "abandoned":
            return .red
        default:
            return .secondary
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Input") {
                    HStack(spacing: 12) {
                        TextField("Barcode", text: $vm.barcode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .submitLabel(.next)
                            .focused($focusedField, equals: .barcode)
                            // If the field is prefilled with "d" and the user starts with "o" or "l",
                            // we don't want to end up with "do..."/"dl...".
                            .onChange(of: vm.barcode) { _ in
                                vm.sanitizeBarcodeDuringTyping()
                            }
                            .onSubmit {
                                vm.commitBarcodePrefix()
                                focusedField = .pages
                            }

                        TextField("Pages", text: $vm.pagesText)
                            .keyboardType(.numberPad)
                            .focused($focusedField, equals: .pages)
                            .frame(width: 110)
                    }

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Status")
                                .font(.footnote)
                                .foregroundStyle(.secondary)

                            Text(isFinished.wrappedValue ? "finished" : "abandoned")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(isFinished.wrappedValue ? .blue : .red)
                        }

                        StatusSwitch(isOn: isFinished)

                        Spacer(minLength: 8)

                        HStack(spacing: 8) {
                            Image(systemName: vm.topBook ? "star.fill" : "star")
                                .foregroundStyle(vm.topBook ? .blue : .secondary)
                            Text("Top")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(vm.topBook ? .blue : .secondary)
                            Toggle("", isOn: $vm.topBook)
                                .labelsHidden()
                                .tint(.blue)
                        }
                    }

                    Button {
                        vm.saveOffline()
                        focusedField = .barcode
                    } label: {
                        Text("Save")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.mint)
                }

                Section {
                    HStack {
                        Text("Queued changes")
                        Spacer()
                        Text("\(vm.queuedCount)/50")
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { await vm.syncNow(showAlerts: true) }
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
                    .buttonStyle(.bordered)
                    .tint(.mint)

                    Button {
                        vm.copyQueuedJSONToClipboard()
                    } label: {
                        Label("Copy queued data (JSON)", systemImage: "doc.on.doc")
                    }
                    .disabled(vm.queuedCount == 0)
                } footer: {
                    Text("Sync is handled automatically in the background whenever the device is online. If a sync attempt fails, your entries stay queued and will be retried.")
                }

                Section("Last entered (max 5)") {
                    if vm.recent.isEmpty {
                        Text("No entries yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(vm.recent) { r in
                            HStack(spacing: 12) {
                                Text(r.barcode)
                                    .font(.system(.body, design: .monospaced))

                                Spacer(minLength: 8)

                                if let p = r.pages {
                                    Text("p. \(p)")
                                        .foregroundStyle(.secondary)
                                }

                                if r.topBook == true {
                                    Image(systemName: "star.fill")
                                        .foregroundStyle(.blue)
                                }

                                if let rs = r.readingStatus {
                                    Text(rs)
                                        .foregroundStyle(statusColor(rs))
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("ZrNet Mobile")
            .toolbarBackground(Color.mint.opacity(0.18), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .tint(.mint)
        .onAppear {
            vm.onAppear()
            focusedField = .barcode
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .onChange(of: focusedField) { newValue in
            // Ensure the "d" prefix is committed whenever we leave the barcode field
            // (e.g. when tapping into Pages).
            if newValue != .barcode {
                vm.commitBarcodePrefix()
            }
        }
        .alert("Info", isPresented: $vm.showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.alertMessage ?? "")
        }
    }
}

/// A simple two-color switch that can show an "on" and "off" state with distinct colors.
/// Used for the finished/abandoned status switch.
private struct StatusSwitch: View {
    @Binding var isOn: Bool

    private var trackColor: Color { isOn ? .blue : .red }

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule(style: .continuous)
                .fill(trackColor.opacity(0.85))
                .frame(width: 58, height: 34)

            Circle()
                .fill(Color.white)
                .shadow(radius: 1, x: 0, y: 1)
                .frame(width: 28, height: 28)
                .padding(3)
        }
        .animation(.easeInOut(duration: 0.18), value: isOn)
        .onTapGesture { isOn.toggle() }
        .accessibilityLabel("Reading status")
        .accessibilityValue(isOn ? "finished" : "abandoned")
    }
}
