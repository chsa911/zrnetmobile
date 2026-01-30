//
//  SyncService.swift
//  
//
//  Created by chsa911 on 29.01.26.
//
import Foundation

// MARK: - SyncService

/// Sends queued PendingStore changes to your zrnet backend and removes applied items from the local queue.
final class SyncService {
    struct Config {
        /// Example: https://yourdomain.com/api  (note the /api)
        let apiBaseURL: URL

        /// Optional bearer token if you later add auth on the backend.
        let bearerToken: String?

        /// Max changes per request.
        let batchSize: Int

        init(apiBaseURL: URL, bearerToken: String? = nil, batchSize: Int = 50) {
            self.apiBaseURL = apiBaseURL
            self.bearerToken = bearerToken
            self.batchSize = batchSize
        }
    }

    enum SyncError: Error, LocalizedError {
        case invalidBaseURL
        case httpStatus(code: Int, body: String?)
        case serverError(message: String)
        case decodeFailed
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .invalidBaseURL:
                return "Invalid API base URL."
            case .httpStatus(let code, let body):
                return "Sync failed with HTTP \(code). \(body ?? "")"
            case .serverError(let message):
                return "Sync server error: \(message)"
            case .decodeFailed:
                return "Failed to decode sync response."
            case .encodeFailed:
                return "Failed to encode sync request."
            }
        }
    }

    private let config: Config
    private let store: PendingStore
    private let session: URLSession

    init(config: Config, store: PendingStore = PendingStore(), session: URLSession = .shared) {
        self.config = config
        self.store = store
        self.session = session
    }

    /// Sync up to `batchSize` changes once.
    @discardableResult
    func syncOnce() async throws -> SyncResponse {
        let pending = try store.fetchPendingChanges(limit: config.batchSize)
        if pending.isEmpty {
            return SyncResponse(applied: [], failed: [])
        }

        let payload = SyncRequest(changes: pending.map { $0.toDTO() })

        let url = config.apiBaseURL.appendingPathComponent("mobile/sync")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let token = config.bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let encoder = JSONEncoder()
        do {
            req.httpBody = try encoder.encode(payload)
        } catch {
            throw SyncError.encodeFailed
        }

        let (data, resp) = try await session.data(for: req)

        guard let http = resp as? HTTPURLResponse else {
            throw SyncError.httpStatus(code: -1, body: nil)
        }

        let bodyString = String(data: data, encoding: .utf8)

        guard (200...299).contains(http.statusCode) else {
            throw SyncError.httpStatus(code: http.statusCode, body: bodyString)
        }

        let decoder = JSONDecoder()
        let result: SyncResponse
        do {
            result = try decoder.decode(SyncResponse.self, from: data)
        } catch {
            // backend might return {error, detail} in some cases; try to surface that
            if let err = try? decoder.decode(ServerErrorEnvelope.self, from: data) {
                throw SyncError.serverError(message: [err.error, err.detail].compactMap { $0 }.joined(separator: " - "))
            }
            throw SyncError.decodeFailed
        }

        // Remove successfully applied items from local queue
        if !result.applied.isEmpty {
            try store.deletePendingChanges(clientChangeIds: result.applied)
        }

        return result
    }

    /// Keep syncing in batches until the queue is empty (or until the server returns failures only).
    /// Returns total applied + failed counts for this run.
    func syncAll() async throws -> (applied: Int, failed: Int) {
        var totalApplied = 0
        var totalFailed = 0

        while true {
            let result = try await syncOnce()
            totalApplied += result.applied.count
            totalFailed += result.failed.count

            // Stop if nothing applied (avoid infinite loop if server refuses everything)
            if result.applied.isEmpty {
                break
            }
        }

        return (totalApplied, totalFailed)
    }
}

// MARK: - DTOs

struct SyncRequest: Codable {
    let changes: [PendingChangeDTO]
}

struct PendingChangeDTO: Codable {
    let clientChangeId: String
    let barcode: String

    let pages: Int?
    let readingStatus: String?
    let readingStatusChangedAt: String?

    let topBook: Bool?
    let topBookSetAt: String?

    let createdAt: String?
    let lastUpdatedAt: String?
}

struct SyncResponse: Codable {
    let applied: [String]
    let failed: [SyncFailure]

    struct SyncFailure: Codable {
        let clientChangeId: String?
        let error: String
    }
}

/// If backend returns { "error": "...", "detail": "..." }
struct ServerErrorEnvelope: Codable {
    let error: String?
    let detail: String?
}

// MARK: - PendingChange mapping
// This expects your PendingChange model to have these properties,
// which matches how PendingStore creates it.

private extension PendingChange {
    func toDTO() -> PendingChangeDTO {
        PendingChangeDTO(
            clientChangeId: self.clientChangeId,
            barcode: self.barcode,
            pages: self.pages,
            readingStatus: self.readingStatus?.rawValue,
            readingStatusChangedAt: self.readingStatusChangedAt,
            topBook: self.topBook,
            topBookSetAt: self.topBookSetAt,
            createdAt: self.createdAt,
            lastUpdatedAt: self.lastUpdatedAt
        )
    }
}
