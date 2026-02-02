import Foundation
import GRDB

enum AddPendingResult {
    case added
    case updated
    case queueFull
}

final class PendingStore {
    private let db: DatabaseQueue

    init(db: DatabaseQueue = AppDatabase.shared.dbQueue) {
        self.db = db
    }

    func queuedCount() throws -> Int {
        try db.read { db in
            try Int.fetchOne(db, sql: "select count(*) from pending_changes") ?? 0
        }
    }

    func fetchPendingChanges(limit: Int = 50) throws -> [PendingChange] {
        try db.read { db in
            try PendingChange.order(sql: "created_at asc").limit(limit).fetchAll(db)
        }
    }

    func fetchRecentBarcodes(limit: Int = 5) throws -> [RecentBarcode] {
        try db.read { db in
            try RecentBarcode.order(sql: "last_seen_at desc").limit(limit).fetchAll(db)
        }
    }

    func deletePendingChanges(clientChangeIds: [String]) throws {
        guard !clientChangeIds.isEmpty else { return }
        try db.write { db in
            let placeholders = Array(repeating: "?", count: clientChangeIds.count).joined(separator: ",")
            try db.execute(
                sql: "delete from pending_changes where client_change_id in (\(placeholders))",
                arguments: StatementArguments(clientChangeIds)
            )
        }
    }

    func clearRecentBarcodes() throws {
        try db.write { db in
            try db.execute(sql: "delete from recent_barcodes")
        }
    }

    /// Save or update a queued change.
    /// - readingStatus can be nil (topBook-only change)
    /// - if topBook == true -> sets topBookSetAt timestamp (ISO8601)
    func addOrUpdatePending(
        barcode rawBarcode: String,
        pages: Int?,
        readingStatus: ReadingStatus?,
        topBook: Bool?
    ) throws -> AddPendingResult {
        let barcode = rawBarcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !barcode.isEmpty else { return .updated }

        return try db.write { db in
            let nowIso = ISO8601.string(Date())

            // timestamps
            let rsAt = (readingStatus != nil) ? nowIso : nil
            let tbAt = (topBook == true) ? nowIso : nil

            // check existing by barcode
            let existing = try PendingChange
                .filter(PendingChange.Columns.barcode == barcode)
                .fetchOne(db)

            if existing == nil {
                let count = try Int.fetchOne(db, sql: "select count(*) from pending_changes") ?? 0
                if count >= 50 { return .queueFull }

                let item = PendingChange(
                    clientChangeId: UUID().uuidString,
                    barcode: barcode,
                    pages: pages,
                    readingStatus: readingStatus,
                    readingStatusChangedAt: rsAt,
                    topBook: topBook,
                    topBookSetAt: tbAt,
                    createdAt: nowIso,
                    lastUpdatedAt: nowIso
                )
                try item.insert(db)
                try upsertRecentBarcode(db,
                                       barcode: barcode,
                                       readingStatus: readingStatus,
                                       pages: pages,
                                       topBook: topBook)
                return .added
            } else {
                // update existing queued row
                var sets: [String] = ["last_updated_at = ?"]
                var args: [DatabaseValueConvertible?] = [nowIso]

                if pages != nil {
                    sets.append("pages = ?")
                    args.append(pages)
                }

                if readingStatus != nil {
                    sets.append("reading_status = ?")
                    args.append(readingStatus!.rawValue)
                    sets.append("reading_status_changed_at = ?")
                    args.append(rsAt)
                }

                if topBook != nil {
                    sets.append("top_book = ?")
                    args.append(topBook)
                    if topBook == true {
                        sets.append("top_book_set_at = ?")
                        args.append(tbAt)
                    } else {
                        // no timestamp required for false
                        sets.append("top_book_set_at = NULL")
                    }
                }

                args.append(barcode)

                try db.execute(
                    sql: "update pending_changes set \(sets.joined(separator: ", ")) where barcode = ?",
                    arguments: StatementArguments(args)
                )

                // For the recent list, keep the most up-to-date known values.
                let effectivePages = pages ?? existing?.pages
                let effectiveStatus = readingStatus ?? existing?.readingStatus
                let effectiveTopBook = topBook ?? existing?.topBook

                try upsertRecentBarcode(db,
                                       barcode: barcode,
                                       readingStatus: effectiveStatus,
                                       pages: effectivePages,
                                       topBook: effectiveTopBook)
                return .updated
            }
        }
    }

    private func upsertRecentBarcode(
        _ db: Database,
        barcode: String,
        readingStatus: ReadingStatus?,
        pages: Int?,
        topBook: Bool?
    ) throws {
        let nowIso = ISO8601.string(Date())
        try db.execute(
            sql: """
                 insert into recent_barcodes (barcode, last_seen_at, reading_status, pages, top_book)
                 values (?, ?, ?, ?, ?)
                 on conflict(barcode) do update set
                   last_seen_at = excluded.last_seen_at,
                   reading_status = excluded.reading_status,
                   pages = excluded.pages,
                   top_book = excluded.top_book
                 """,
            arguments: [barcode, nowIso, readingStatus?.rawValue, pages, topBook]
        )
        try db.execute(
            sql: """
                 delete from recent_barcodes
                 where barcode not in (
                   select barcode from recent_barcodes
                   order by last_seen_at desc
                   limit 5
                 )
                 """
        )
    }
}