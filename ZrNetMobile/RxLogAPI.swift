    import Foundation

// MARK: - Batch Sync DTOs

struct MobileSyncRequest: Codable {
    var changes: [MobileChange]
}

struct MobileChange: Codable {
    var clientChangeId: String
    var barcode: String
    var pages: Int?

    // optional: allow topBook-only changes
    var readingStatus: String?
    var readingStatusChangedAt: String?

    // NEW: topBook support
    var topBook: Bool?
    var topBookSetAt: String? // required when topBook == true
}

struct MobileSyncResponse: Codable {
    var results: [MobileSyncResult]
}

struct MobileSyncResult: Codable {
    var clientChangeId: String
    var status: String          // applied | needs_review | rejected
    var bookId: String?
    var issueId: String?
    var errorCode: String?
}

final class RxLogAPI {
    let baseURL: URL

    init(baseURL: URL) {
        self.baseURL = baseURL
    }

    func syncBatch(_ body: MobileSyncRequest) async throws -> MobileSyncResponse {
        let url = baseURL.appendingPathComponent("/api/mobile/sync")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let r = resp as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        if !(200..<300).contains(r.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? "<no body>"
            throw NSError(domain: "RxLogHTTP", code: r.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "HTTP \(r.statusCode): \(text)"
            ])
        }

        return try JSONDecoder().decode(MobileSyncResponse.self, from: data)
    }
}
