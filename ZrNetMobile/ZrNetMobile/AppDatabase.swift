import Foundation
import GRDB

final class AppDatabase {
    static let shared = AppDatabase()
    let dbQueue: DatabaseQueue

    private init() {
        let fm = FileManager.default
        let folderURL = try! fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let dbURL = folderURL.appendingPathComponent("rxlog_mobile.sqlite")
        dbQueue = try! DatabaseQueue(path: dbURL.path)

        try! migrator.migrate(dbQueue)
    }

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        // v1
        migrator.registerMigration("createTables_v1") { db in
            try db.create(table: "pending_changes", ifNotExists: true) { t in
                t.column("client_change_id", .text).primaryKey()
                t.column("barcode", .text).notNull()
                t.column("pages", .integer)
                t.column("reading_status", .text).notNull()
                t.column("reading_status_changed_at", .text).notNull()
                t.column("created_at", .text).notNull()
                t.column("last_updated_at", .text).notNull()
            }

            try db.create(index: "idx_pending_changes_barcode_unique",
                          on: "pending_changes",
                          columns: ["barcode"],
                          unique: true,
                          ifNotExists: true)

            try db.create(table: "recent_barcodes", ifNotExists: true) { t in
                t.column("barcode", .text).primaryKey()
                t.column("last_seen_at", .text).notNull()
                t.column("reading_status", .text)
            }

            try db.create(index: "idx_recent_barcodes_last_seen_at",
                          on: "recent_barcodes",
                          columns: ["last_seen_at"],
                          ifNotExists: true)
        }

        // v2 (adds top book + makes reading_status optional for topBook-only changes)
        migrator.registerMigration("pending_changes_v2_top_book") { db in
            // pending queue can be safely reset on upgrade
            if try db.tableExists("pending_changes") {
                try db.drop(table: "pending_changes")
            }

            try db.create(table: "pending_changes") { t in
                t.column("client_change_id", .text).primaryKey()
                t.column("barcode", .text).notNull()
                t.column("pages", .integer)

                // now optional (so you can queue topBook-only changes)
                t.column("reading_status", .text)
                t.column("reading_status_changed_at", .text)

                // NEW
                t.column("top_book", .boolean)
                t.column("top_book_set_at", .text)

                t.column("created_at", .text).notNull()
                t.column("last_updated_at", .text).notNull()
            }

            try db.create(index: "idx_pending_changes_barcode_unique",
                          on: "pending_changes",
                          columns: ["barcode"],
                          unique: true,
                          ifNotExists: true)
        }

        // v3 (add optional display fields to recent list)
        migrator.registerMigration("recent_barcodes_v3_add_fields") { db in
            guard try db.tableExists("recent_barcodes") else { return }

            let cols = try db.columns(in: "recent_barcodes").map { $0.name }
            try db.alter(table: "recent_barcodes") { t in
                if !cols.contains("pages") {
                    t.add(column: "pages", .integer)
                }
                if !cols.contains("top_book") {
                    t.add(column: "top_book", .boolean)
                }
            }
        }

        return migrator
    }
}

enum ISO8601 {
    static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func string(_ date: Date) -> String {
        formatter.string(from: date)
    }
}