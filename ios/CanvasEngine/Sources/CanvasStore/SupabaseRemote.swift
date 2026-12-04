// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// How requests leave the device. The one implementation that talks to the
/// network is `URLSessionTransport`; tests put their own in.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Plain `URLSession`, without cookies, a URL cache or anything else kept on
/// disk: what the server sends is kept by the store, in the account's
/// database, and nowhere else.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

public let FILES_BUCKET = "files"

/// The Supabase backend over plain HTTPS: PostgREST (`/rest/v1`), and Storage
/// (`/storage/v1`). The same requests supabase-js makes for the web app
/// (web/src/app/_lib/store/remote.ts), so both clients use the database the
/// same way.
public final class SupabaseRemote: Remote, @unchecked Sendable {
    private let url: URL
    private let anonKey: String
    private let transport: HTTPTransport
    /// A valid access token of the session, or nil when there is none.
    private let token: @Sendable () async -> String?

    public init(url: URL, anonKey: String, transport: HTTPTransport, token: @escaping @Sendable () async -> String?) {
        self.url = url
        self.anonKey = anonKey
        self.transport = transport
        self.token = token
    }

    // ── Requests ────────────────────────────────────────────────────────

    private func endpoint(_ path: String, _ query: [(String, String)] = []) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + path
        if !query.isEmpty {
            // "+" and "," must not reach PostgREST as a space or a separator inside a value.
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "+&=")
            components.percentEncodedQuery = query.map { name, value in
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }.joined(separator: "&")
        }
        return components.url!
    }

    func send(
        _ method: String, _ path: String, query: [(String, String)] = [], json: Any? = nil, body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard let token = await token() else { throw RemoteError(.auth, "not signed in") }
        var request = URLRequest(url: endpoint(path, query))
        request.httpMethod = method
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let body {
            request.httpBody = body
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw RemoteError(.offline, error.localizedDescription)
        }
        if (200..<300).contains(response.statusCode) { return data }
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = answer?["code"] as? String
        let message = (answer?["message"] as? String) ?? (answer?["error"] as? String) ?? (answer?["msg"] as? String)
        throw classify(code: code, message: message ?? "HTTP \(response.statusCode)", status: response.statusCode)
    }

    func rows(_ data: Data) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]) ?? []
    }

    func rpc(_ name: String, _ arguments: [String: Any]) async throws -> Data {
        try await send("POST", "/rest/v1/rpc/\(name)", json: arguments)
    }

    private func int(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? Int(value as? String ?? "") ?? 0
    }

    // ── Boards ──────────────────────────────────────────────────────────

    public func appendPatch(_ boardId: String, _ patchId: String, _ body: [UInt8]) async throws -> Int {
        let data = try await rpc("append_patch_b64", ["p_board_id": boardId, "p_body": toBase64(body), "p_patch_id": patchId])
        return int(try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    public func boardChanges(_ boardId: String, _ afterSeq: Int) async throws -> [Change] {
        var out: [Change] = []
        var after = afterSeq
        while true {
            let page = rows(try await rpc("board_changes_b64", ["p_after_seq": after, "p_board_id": boardId]))
            for row in page {
                guard let kind = ChangeKind(rawValue: row["kind"] as? String ?? "") else { continue }
                out.append(Change(body: fromBase64(row["body"] as? String ?? ""), kind: kind, seq: int(row["seq"])))
            }
            // Rows come in seq order; a full page means there may be more.
            if page.count < PAGE { return out }
            after = int(page[page.count - 1]["seq"])
        }
    }

    public func compactBoard(_ boardId: String, _ snapshot: [UInt8], _ seq: Int) async throws -> Bool {
        let data = try await rpc("compact_board_b64", ["p_board_id": boardId, "p_seq": seq, "p_snapshot": toBase64(snapshot)])
        return ((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? Bool) ?? false
    }

    public func billingState() async throws -> BillingState {
        try JSONDecoder().decode(BillingState.self, from: try await rpc("get_billing_state", [:]))
    }

    // ── Library ─────────────────────────────────────────────────────────

    public func listNodes() async throws -> [NodeRow] {
        var out: [NodeRow] = []
        var from = 0
        while true {
            let data = try await send(
                "GET", "/rest/v1/library_nodes",
                query: [
                    ("select", "id,parent_id,kind,name,sort_order,deleted,deleted_at,created_at,updated_at,owner_id"), ("order", "id"),
                    ("offset", String(from)), ("limit", String(PAGE)),
                ]
            )
            let page = try JSONDecoder().decode([NodeRow].self, from: data)
            out.append(contentsOf: page)
            if page.count < PAGE { return out }
            from += PAGE
        }
    }

    public func insertNode(_ row: NodeRow) async throws {
        var body: [String: Any] = [
            "created_at": row.created_at, "deleted": row.deleted, "id": row.id, "kind": row.kind.rawValue, "name": row.name,
            "parent_id": row.parent_id ?? NSNull() as Any, "sort_order": row.sort_order,
        ]
        // The tree's owner (collaboration §2.3): inside someone else's shared
        // folder the node is theirs, so it is sent rather than left to the default.
        if let owner = row.owner_id { body["owner_id"] = owner }
        _ = try await send(
            "POST", "/rest/v1/library_nodes", query: [("on_conflict", "id")], json: body,
            headers: ["Prefer": "resolution=ignore-duplicates,return=minimal"]
        )
    }

    public func updateNode(_ id: String, _ patch: NodePatch) async throws {
        _ = try await send("PATCH", "/rest/v1/library_nodes", query: [("id", "eq.\(id)")], json: patch.json, headers: ["Prefer": "return=minimal"])
    }

    public func deleteNode(_ id: String) async throws {
        _ = try await send("DELETE", "/rest/v1/library_nodes", query: [("id", "eq.\(id)")], headers: ["Prefer": "return=minimal"])
    }

    // ── Stickers ────────────────────────────────────────────────────────

    public func listStickers() async throws -> [StickerRow] {
        var out: [StickerRow] = []
        var from = 0
        while true {
            let data = try await send(
                "GET", "/rest/v1/stickers",
                query: [
                    ("select", "id,number,width,height,body,file_hashes,deleted,created_at,updated_at"), ("order", "id"),
                    ("offset", String(from)), ("limit", String(PAGE)),
                ]
            )
            let page = rows(data)
            for row in page {
                out.append(StickerRow(
                    body: fromBytea(row["body"] as? String ?? ""), created_at: row["created_at"] as? String ?? "",
                    deleted: row["deleted"] as? Bool ?? false, file_hashes: row["file_hashes"] as? [String] ?? [],
                    height: (row["height"] as? NSNumber)?.doubleValue ?? 0, id: row["id"] as? String ?? "", number: int(row["number"]),
                    updated_at: row["updated_at"] as? String ?? "", width: (row["width"] as? NSNumber)?.doubleValue ?? 0
                ))
            }
            if page.count < PAGE { return out }
            from += PAGE
        }
    }

    public func upsertSticker(_ row: StickerRow) async throws {
        let body: [String: Any] = [
            "body": toBytea(row.body), "created_at": row.created_at, "deleted": row.deleted, "file_hashes": row.file_hashes,
            "height": row.height, "id": row.id, "number": row.number, "width": row.width,
        ]
        _ = try await send(
            "POST", "/rest/v1/stickers", query: [("on_conflict", "id")], json: body,
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    // ── Preferences ─────────────────────────────────────────────────────

    public func getPreferences() async throws -> PreferencesRow? {
        let data = try await send(
            "GET", "/rest/v1/user_preferences", query: [("select", "quick_colours,custom_colours,updated_at"), ("limit", "1")]
        )
        guard let row = rows(data).first else { return nil }
        return PreferencesRow(
            custom_colours: row["custom_colours"] as? [String] ?? [], quick_colours: row["quick_colours"] as? [String] ?? [],
            updated_at: row["updated_at"] as? String
        )
    }

    public func upsertPreferences(_ row: PreferencesRow) async throws {
        let body: [String: Any] = ["custom_colours": row.custom_colours, "quick_colours": row.quick_colours]
        _ = try await send(
            "POST", "/rest/v1/user_preferences", query: [("on_conflict", "user_id")], json: body,
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    // ── Files ───────────────────────────────────────────────────────────

    public func fileExists(_ path: String) async throws -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let name = String(parts.last ?? "")
        let folder = parts.dropLast().joined(separator: "/")
        let data = try await send(
            "POST", "/storage/v1/object/list/\(FILES_BUCKET)", json: ["prefix": folder, "limit": 1, "offset": 0, "search": name]
        )
        return rows(data).contains { $0["name"] as? String == name }
    }

    public func uploadFile(_ path: String, _ bytes: Data, _ contentType: String) async throws {
        do {
            _ = try await send(
                "POST", "/storage/v1/object/\(FILES_BUCKET)/\(path)", body: bytes,
                headers: ["Content-Type": contentType, "cache-control": "max-age=31536000", "x-upsert": "false"]
            )
        } catch let error as RemoteError {
            // "The resource already exists": the name is the content hash, so
            // it is the same file and there is nothing more to do.
            if error.failure == .rejected && matches(error.message, "exists|duplicate") { return }
            throw error
        }
    }

    public func downloadFile(_ path: String) async throws -> Data? {
        do {
            return try await send("GET", "/storage/v1/object/\(FILES_BUCKET)/\(path)")
        } catch let error as RemoteError {
            if error.failure == .rejected { return nil }
            throw error
        }
    }

    public func recordBoardFile(_ boardId: String, _ hash: String, _ ext: String, _ byteSize: Int, owner: String?) async throws {
        var row: [String: Any] = ["board_id": boardId, "byte_size": byteSize, "ext": ext, "hash": hash]
        if let owner { row["owner_id"] = owner }
        _ = try await send(
            "POST", "/rest/v1/board_files", query: [("on_conflict", "board_id,hash")],
            json: row,
            headers: ["Prefer": "resolution=ignore-duplicates,return=minimal"]
        )
    }

    public func unusedBoardFiles(_ boardId: String, _ keep: [String]) async throws -> [UnusedFile] {
        rows(try await rpc("unused_board_files", ["p_board_id": boardId, "p_keep": keep])).map {
            UnusedFile(ext: $0["ext"] as? String ?? "", hash: $0["hash"] as? String ?? "", path: $0["path"] as? String ?? "")
        }
    }

    public func removeFiles(_ paths: [String]) async throws {
        if paths.isEmpty { return }
        _ = try await send("DELETE", "/storage/v1/object/\(FILES_BUCKET)", json: ["prefixes": paths])
    }

    public func forgetBoardFiles(_ boardId: String, _ keep: [String], _ before: String) async throws {
        // Listed in full first (a board can hold more than one page of rows),
        // ordered by hash so the pages do not shift; then deleted by hash in
        // small batches, because `keep` can be long and would not fit in a URL.
        var hashes: [String] = []
        var from = 0
        while true {
            let data = try await send(
                "GET", "/rest/v1/board_files",
                query: [
                    ("select", "hash"), ("board_id", "eq.\(boardId)"), ("created_at", "lt.\(before)"), ("order", "hash"),
                    ("offset", String(from)), ("limit", String(PAGE)),
                ]
            )
            let page = rows(data)
            hashes.append(contentsOf: page.compactMap { $0["hash"] as? String })
            if page.count < PAGE { break }
            from += PAGE
        }
        let kept = Set(keep)
        let gone = hashes.filter { !kept.contains($0) }
        var at = 0
        while at < gone.count {
            let batch = gone[at..<min(at + 50, gone.count)]
            _ = try await send(
                "DELETE", "/rest/v1/board_files",
                query: [("board_id", "eq.\(boardId)"), ("created_at", "lt.\(before)"), ("hash", "in.(\(batch.joined(separator: ",")))")],
                headers: ["Prefer": "return=minimal"]
            )
            at += 50
        }
    }
}

private func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}
