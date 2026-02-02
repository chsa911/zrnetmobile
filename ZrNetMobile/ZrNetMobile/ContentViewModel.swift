import Foundation
import Combine
import UIKit

// MARK: - Config

enum AppConfig {
    /// Reads the server base URL from Info.plist key `ZRNET_BASE_URL`.
    ///
    /// You can set either:
    /// - https://your-domain.com           (recommended)
    /// - https://your-domain.com/api
    ///
    /// This helper ensures the returned URL always ends with `/api`.
    static var apiBaseURL: URL {
        let s = (Bundle.main.object(forInfoDictionaryKey: "ZRNET_BASE_URL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let fallback = "https://staging.zenreader.net" // no /api needed
        let raw = (s?.isEmpty == false) ? s! : fallback

        guard let url = URL(string: raw) else {
            fatalError("Invalid ZRNET_BASE_URL: \(raw)")
        }

        return ensureApiBaseURL(url)
    }

    /// Optional bearer token for `/api/mobile/sync` (Info.plist key `ZRNET_BEARER_TOKEN`).
    /// (Backend currently does not require it, but you can add auth later.)
    static var bearerToken: String? {
        let s = (Bundle.main.object(forInfoDictionaryKey: "ZRNET_BEARER_TOKEN") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty == false) ? s : nil
    }

    private static func ensureApiBaseURL(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var path = comps.path

        // normalize trailing slash
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }

        if !path.lowercased().hasSuffix("/api") {
            if path == "" || path == "/" {
                path = "/api"
            } else {
                path += "/api"
            }
        }

        comps.path = path
        return comps.url ?? url
    }
}

// MARK: - ViewModel

@MainActor
final class ContentViewModel: ObservableObject {
    // Default prefix "d" to speed up entry (e.g. typing "n001" becomes "dn001").
    @Published var barcode: String = "d"
    @Published var pagesText: String = ""
    @Published var readingStatus: ReadingStatus = .finished
    @Published var topBook: Bool = false

    @Published var recent: [RecentBarcode] = []
    @Published var queuedCount: Int = 0
    @Published var isSyncing: Bool = false

    @Published var alertMessage: String?
    @Published var showAlert: Bool = false

    private let store: PendingStore
    private let net: NetworkMonitor
    private let sync: SyncService

    // Periodic retry while the app is in the foreground.
    private var retryCancellable: AnyCancellable?

    init(store: PendingStore = PendingStore(), net: NetworkMonitor = NetworkMonitor()) {
        self.store = store
        self.net = net
        self.sync = SyncService(
            config: .init(apiBaseURL: AppConfig.apiBaseURL, bearerToken: AppConfig.bearerToken),
            store: store
        )
    }

    /// Normalizes barcode input so entry can be fast and consistent.
    /// - trims whitespace
    /// - removes spaces
    /// - lowercases
    /// - supports a single *letter prefix* (currently: d / o / l)
    /// - if no known prefix is present, defaults to "d" (e.g. "n001" -> "dn001")
    /// - fixes common "default d" typing artifact: "dog001" -> "og001", "dl001" -> "l001"
    private func normalizeBarcode(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: " ", with: "")
        s = s.lowercased()
        guard !s.isEmpty else { return s }

        // Collapse multiple leading 'd' characters (e.g. "ddp001" -> "dp001").
        while s.count >= 2, s.hasPrefix("dd") {
            s.remove(at: s.index(after: s.startIndex))
        }

        // If the field is prefilled with "d" and the user starts with another valid prefix,
        // we may end up with "do..." or "dl...". In that case, drop the leading "d".
        if s.count >= 2, s.hasPrefix("d") {
            let second = s[s.index(after: s.startIndex)]
            if second == "o" || second == "l" {
                s.removeFirst()
            }
        }

        // Keep known prefixes as-is; otherwise default to "d".
        if let first = s.first, first == "d" || first == "o" || first == "l" {
            return s
        }
        return "d" + s
    }

    /// Light-weight sanitization while the user types (does NOT add a default prefix).
    /// This prevents accidental "dog..." when the field is prefilled with "d" and the user wants "o...".
    func sanitizeBarcodeDuringTyping() {
        var s = barcode.replacingOccurrences(of: " ", with: "").lowercased()
        guard !s.isEmpty else { return }

        // Fix "dd..." while typing.
        while s.count >= 2, s.hasPrefix("dd") {
            s.remove(at: s.index(after: s.startIndex))
        }

        // Fix "do..."/"dl..." -> "o..."/"l..." while typing.
        if s.count >= 2, s.hasPrefix("d") {
            let second = s[s.index(after: s.startIndex)]
            if second == "o" || second == "l" {
                s.removeFirst()
            }
        }

        if s != barcode {
            barcode = s
        }
    }

    /// Commits the "d" prefix into the field (useful when moving focus from barcode -> pages).
    func commitBarcodePrefix() {
        let normalized = normalizeBarcode(barcode)
        if normalized != barcode { barcode = normalized }
    }

    private func resetAfterSave() {
        // Always reset to defaults after saving so the user can enter the next item quickly.
        barcode = "d"
        pagesText = ""
        readingStatus = .finished
        topBook = false
    }

    private func resetAfterSyncAttempt() {
        // Always reset UI defaults after a sync attempt so the user can keep entering data.
        readingStatus = .finished
        topBook = false
    }

    private func startRetryLoop() {
        retryCancellable?.cancel()
        // Best-effort retry every 5 minutes while the app is open.
        retryCancellable = Timer.publish(every: 5 * 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.autoSyncIfNeeded() }
            }
    }

    func onAppear() {
        refresh()

        net.onBecameOnline = { [weak self] in
            guard let self else { return }
            Task { await self.autoSyncIfNeeded() }
        }
        net.start()

        startRetryLoop()

        Task { await autoSyncIfNeeded() }
    }

    func refresh() {
        do {
            queuedCount = try store.queuedCount()
            recent = try store.fetchRecentBarcodes(limit: 5)
        } catch {
            alertMessage = "DB error: \(error)"
            showAlert = true
        }
    }

    func saveOffline() {
        let b = normalizeBarcode(barcode)
        // Default is "d"; treat that as empty input.
        guard b.count > 1 else {
            alertMessage = "Please enter a barcode."
            showAlert = true
            return
        }

        let pages: Int? = {
            let t = pagesText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            return Int(t)
        }()

        do {
            let rs: ReadingStatus? = readingStatus
            let result = try store.addOrUpdatePending(
                barcode: b,
                pages: pages,
                readingStatus: rs,
                topBook: topBook
            )

            switch result {
            case .added:
                resetAfterSave()
            case .updated:
                resetAfterSave()
            case .queueFull:
                alertMessage = "Queue full (50). Please sync first."
                showAlert = true
            }

            refresh()
            Task { await autoSyncIfNeeded() }
        } catch {
            alertMessage = "Save failed: \(error)"
            showAlert = true
        }
    }

    func autoSyncIfNeeded() async {
        if isSyncing { return }
        if !net.isOnline { return }

        do {
            let count = try store.queuedCount()
            if count > 0 {
                await syncNow(showAlerts: false)
            }
        } catch {
            // ignore
        }
    }

    func syncNow(showAlerts: Bool = true) async {
        if isSyncing { return }
        isSyncing = true
        defer {
            isSyncing = false
            resetAfterSyncAttempt()
        }

        do {
            // Sync in a loop until the queue is empty (or the server refuses everything).
            var totalApplied = 0
            var allFailed: [SyncResponse.SyncFailure] = []

            while true {
                let resp = try await sync.syncOnce()
                totalApplied += resp.applied.count
                allFailed.append(contentsOf: resp.failed)

                // stop if nothing was applied (avoid infinite loop)
                if resp.applied.isEmpty { break }
            }

            // Keep the recent list as a small "local log" (max 5) even after successful sync.

            if showAlerts {
                if let f = allFailed.first {
                    let idPart = f.clientChangeId.map { " (\($0))" } ?? ""
                    alertMessage = "Some changes failed\(idPart): \(f.error)"
                    showAlert = true
                } else if totalApplied > 0 {
                    alertMessage = "Synced \(totalApplied) change\(totalApplied == 1 ? "" : "s")."
                    showAlert = true
                }
            }
            
            refresh()
        } catch {
            if showAlerts {
                alertMessage = "Sync failed: \(error)"
                showAlert = true
            }
            // Keep everything queued; we'll retry automatically.
            refresh()
        }
    }

    /// Copies the queued changes (including pages) as JSON to the clipboard.
    /// Useful as a "break-glass" backup if you ever need to reinstall the app.
    func copyQueuedJSONToClipboard() {
        do {
            let changes = try store.fetchPendingChanges(limit: 50)
            let export = QueueExport(exportedAt: ISO8601.string(Date()), changes: changes)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(export)
            UIPasteboard.general.string = String(decoding: data, as: UTF8.self)

            alertMessage = "Copied queued data to clipboard (JSON)."
            showAlert = true
        } catch {
            alertMessage = "Export failed: \(error)"
            showAlert = true
        }
    }
}

private struct QueueExport: Codable {
    var exportedAt: String
    var changes: [PendingChange]
}
