import Foundation
import Combine

// MARK: - Config

enum AppConfig {
    /// Reads the API base URL from Info.plist key `ZRNET_BASE_URL` (recommended).
    /// Falls back to localhost-style URL if missing.
    static var apiBaseURL: URL {
        let s = (Bundle.main.object(forInfoDictionaryKey: "ZRNET_BASE_URL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Fallback: change if you want
        let fallback = "https://staging.zenreader.net/api"

        return URL(string: (s?.isEmpty == false) ? s! : fallback)!
    }
}

// MARK: - UI choices

enum ReadingStatusChoice: String, CaseIterable, Identifiable {
    case noChange = "no_change"
    case inProgress = "in_progress"
    case finished = "finished"
    case abandoned = "abandoned"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .noChange: return "no change"
        case .inProgress: return "in progress"
        case .finished: return "finished"
        case .abandoned: return "abandoned"
        }
    }

    var toReadingStatus: ReadingStatus? {
        switch self {
        case .noChange: return nil
        case .inProgress: return .inProgress
        case .finished: return .finished
        case .abandoned: return .abandoned
        }
    }
}

// MARK: - ViewModel

@MainActor
final class ContentViewModel: ObservableObject {
    @Published var barcode: String = ""
    @Published var pagesText: String = ""
    @Published var readingChoice: ReadingStatusChoice = .finished
    @Published var topBook: Bool = false

    @Published var recent: [RecentBarcode] = []
    @Published var queuedCount: Int = 0
    @Published var isSyncing: Bool = false

    @Published var alertMessage: String?
    @Published var showAlert: Bool = false

    private let store = PendingStore()
    private let net = NetworkMonitor()
    private let api = RxLogAPI(baseURL: AppConfig.apiBaseURL)

    func onAppear() {
        refresh()

        net.onBecameOnline = { [weak self] in
            guard let self else { return }
            Task { await self.autoSyncIfNeeded() }
        }
        net.start()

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
        let b = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else {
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
            let rs = readingChoice.toReadingStatus
            let result = try store.addOrUpdatePending(
                barcode: b,
                pages: pages,
                readingStatus: rs,
                topBook: topBook
            )

            switch result {
            case .added:
                barcode = ""
                pagesText = ""
            case .updated:
                break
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
                await syncNow()
            }
        } catch {
            // ignore
        }
    }

    func syncNow() async {
        if isSyncing { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let pending = try store.fetchPendingChanges(limit: 50)
            if pending.isEmpty {
                refresh()
                return
            }

            let changes: [MobileChange] = pending.map { p in
                MobileChange(
                    clientChangeId: p.clientChangeId,
                    barcode: p.barcode,
                    pages: p.pages,
                    readingStatus: p.readingStatus?.rawValue,
                    readingStatusChangedAt: p.readingStatusChangedAt,
                    topBook: p.topBook,
                    topBookSetAt: p.topBookSetAt
                )
            }

            let resp = try await api.syncBatch(MobileSyncRequest(changes: changes))

            let doneIds = resp.results
                .filter { $0.status == "applied" || $0.status == "needs_review" }
                .map { $0.clientChangeId }

            try store.deletePendingChanges(clientChangeIds: doneIds)

            if try store.queuedCount() == 0 {
                try store.clearRecentBarcodes()
            }

            if let rej = resp.results.first(where: { $0.status == "rejected" }) {
                alertMessage = "Rejected: \(rej.errorCode ?? "unknown")"
                showAlert = true
            }

            refresh()
        } catch {
            alertMessage = "Sync failed: \(error)"
            showAlert = true
        }
    }
}
