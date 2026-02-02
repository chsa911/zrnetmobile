import Foundation
import Network
import Combine
import GRDB

enum ReadingStatus: String, CaseIterable, Codable {
    case inProgress = "in_progress"
    case finished
    case abandoned
}

struct PendingChange: Codable, FetchableRecord, PersistableRecord, TableRecord, Identifiable {
    static let databaseTableName = "pending_changes"

    enum Columns: String, ColumnExpression {
        case clientChangeId = "client_change_id"
        case barcode
        case pages
        case readingStatus = "reading_status"
        case readingStatusChangedAt = "reading_status_changed_at"
        case topBook = "top_book"
        case topBookSetAt = "top_book_set_at"
        case createdAt = "created_at"
        case lastUpdatedAt = "last_updated_at"
    }

    var clientChangeId: String
    var barcode: String
    var pages: Int?

    var readingStatus: ReadingStatus?
    var readingStatusChangedAt: String?

    var topBook: Bool?
    var topBookSetAt: String?

    var createdAt: String
    var lastUpdatedAt: String

    var id: String { clientChangeId }

    init(
        clientChangeId: String,
        barcode: String,
        pages: Int?,
        readingStatus: ReadingStatus?,
        readingStatusChangedAt: String?,
        topBook: Bool?,
        topBookSetAt: String?,
        createdAt: String,
        lastUpdatedAt: String
    ) {
        self.clientChangeId = clientChangeId
        self.barcode = barcode
        self.pages = pages
        self.readingStatus = readingStatus
        self.readingStatusChangedAt = readingStatusChangedAt
        self.topBook = topBook
        self.topBookSetAt = topBookSetAt
        self.createdAt = createdAt
        self.lastUpdatedAt = lastUpdatedAt
    }

    init(row: Row) {
        clientChangeId = row["client_change_id"]
        barcode = row["barcode"]
        pages = row["pages"]

        if let rs: String = row["reading_status"] {
            readingStatus = ReadingStatus(rawValue: rs)
        } else {
            readingStatus = nil
        }
        readingStatusChangedAt = row["reading_status_changed_at"]

        topBook = row["top_book"]
        topBookSetAt = row["top_book_set_at"]

        createdAt = row["created_at"]
        lastUpdatedAt = row["last_updated_at"]
    }

    func encode(to container: inout PersistenceContainer) {
        container["client_change_id"] = clientChangeId
        container["barcode"] = barcode
        container["pages"] = pages

        container["reading_status"] = readingStatus?.rawValue
        container["reading_status_changed_at"] = readingStatusChangedAt

        container["top_book"] = topBook
        container["top_book_set_at"] = topBookSetAt

        container["created_at"] = createdAt
        container["last_updated_at"] = lastUpdatedAt
    }
}

struct RecentBarcode: Codable, FetchableRecord, PersistableRecord, TableRecord, Identifiable {
    static let databaseTableName = "recent_barcodes"

    enum Columns: String, ColumnExpression {
        case barcode
        case lastSeenAt = "last_seen_at"
        case readingStatus = "reading_status"
        case pages
        case topBook = "top_book"
    }

    var barcode: String
    var lastSeenAt: String
    var readingStatus: String?
    var pages: Int?
    var topBook: Bool?

    var id: String { barcode }

    init(barcode: String, lastSeenAt: String, readingStatus: String?, pages: Int?, topBook: Bool?) {
        self.barcode = barcode
        self.lastSeenAt = lastSeenAt
        self.readingStatus = readingStatus
        self.pages = pages
        self.topBook = topBook
    }

    init(row: Row) {
        barcode = row["barcode"]
        lastSeenAt = row["last_seen_at"]
        readingStatus = row["reading_status"]
        pages = row["pages"]
        topBook = row["top_book"]
    }

    func encode(to container: inout PersistenceContainer) {
        container["barcode"] = barcode
        container["last_seen_at"] = lastSeenAt
        container["reading_status"] = readingStatus
        container["pages"] = pages
        container["top_book"] = topBook
    }
}
