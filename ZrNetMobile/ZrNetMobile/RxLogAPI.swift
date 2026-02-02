import Foundation

// NOTE:
// This file originally held an older sync client that expected a different
// response shape. The current backend returns { applied: [...], failed: [...] }.
// Prefer using `SyncService` (SyncService.swift). This file is kept so the
// project continues to compile even if older references exist.

// MARK: - Batch Sync DTOs

struct MobileSyncRequest: Codable {
    var changes: [MobileChange]
}

struct MobileChange: Codable {
    var clientChangeId: String
    var barcode: String
    var pages: Int?

    var readingStatus: String?
    var readingStatusChangedAt: String?

    var topBook: Bool?
    var topBookSetAt: String?
}

struct MobileSyncResponse: Codable {
    var applied: [String]
    var failed: [MobileSyncFailure]
}

struct MobileSyncFailure: Codable {
    var clientChangeId: String?
    var error: String
}

@available(*, deprecated, message: "Use SyncService instead")
final class RxLogAPI {
    let apiBaseURL: URL

    /// Accepts either https://your-domain.com or https://your-domain.com/api
    init(baseURL: URL) {
        self.apiBaseURL = RxLogAPI.ensureApiBaseURL(baseURL)
    }

    func syncBatch(_ body: MobileSyncRequest) async throws -> MobileSyncResponse {
        let url = apiBaseURL.appendingPathComponent("mobile/sync")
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

    private static func ensureApiBaseURL(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var path = comps.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        if !path.lowercased().hasSuffix("/api") {
            if path == "" || path == "/" { path = "/api" }
            else { path += "/api" }
        }
        comps.path = path
        return comps.url ?? url
    }
}
