import Foundation

extension MVApiClient {

    /// `before` is the id of the last order of the previous page -- the same cursor shape
    /// `listSpamReview` uses. `favorites` narrows to starred orders; `query` is the server's fuzzy
    /// filter over merchant, subject, status and summary and is omitted when blank. `kind` is
    /// `all`, `ticket`, `order` or `other`; `sort` is `activity` (newest mail or file first) or
    /// `event` (the ticket timeline's date, newest date first).
    public func listOrders(
        state: String = "all", favorites: Bool = false, kind: String = "all", sort: String = "activity",
        query: String? = nil, before: UUID? = nil, limit: Int = 50
    ) async throws -> OrderListResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "kind", value: kind), URLQueryItem(name: "sort", value: sort),
        ]
        if favorites { items.append(URLQueryItem(name: "favorites", value: "true")) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let before { items.append(URLQueryItem(name: "before", value: before.uuidString)) }
        return try await send(path: "/api/orders", query: items)
    }

    public func getOrder(id: UUID) async throws -> OrderDetail {
        try await send(path: "/api/orders/\(id)")
    }

    /// Flips whichever flags the request names and returns the order as it now stands.
    public func updateOrder(id: UUID, _ update: OrderUpdateRequest) async throws -> OrderDetail {
        try await send(
            path: "/api/orders/\(id)", method: "PATCH", body: try Self.encodeBody(update))
    }

    public func deleteOrder(id: UUID) async throws {
        try await sendNoContent(path: "/api/orders/\(id)", method: "DELETE")
    }

    /// Enqueues a manual rewrite -- the order's `text_stale` flag, not this call's response, is
    /// what a screen reads to know a new summary is on its way.
    public func rewriteOrder(id: UUID) async throws {
        try await sendNoContent(path: "/api/orders/\(id)/rewrite", method: "POST")
    }

    public func mergeOrder(id: UUID, into: UUID) async throws -> OrderDetail {
        try await send(
            path: "/api/orders/\(id)/merge", method: "POST", body: try Self.encodeBody(OrderMergeRequest(into: into))
        )
    }

    /// `mailKey` is the mail's own `order_mails.id` (`OrderMailOut.key`), never `messageId`.
    /// Returns the order the mail left, or `nil` when removing it emptied the order and deleted
    /// it. The server answers `{"order": <detail or null>}`; an earlier one answered a bare
    /// order, or a `204` with no body for the deleted case, and both still read the same here.
    public func detachOrderMail(orderId: UUID, mailKey: UUID, moveTo: UUID? = nil) async throws -> OrderDetail? {
        let (data, response) = try await rawSend(
            path: "/api/orders/\(orderId)/mails/\(mailKey)/detach", method: "POST", query: [],
            body: try Self.encodeBody(OrderDetachRequest(moveTo: moveTo)), contentType: "application/json"
        )
        try checkStatus(response: response, data: data)
        return try Self.decodeDetachAnswer(data)
    }

    static func decodeDetachAnswer(_ data: Data) throws -> OrderDetail? {
        guard !data.isEmpty else { return nil }
        do {
            if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                object.keys.contains("order")
            {
                return try JSONDecoder.mvDefault.decode(OrderDetachResponse.self, from: data).order
            }
            return try JSONDecoder.mvDefault.decode(OrderDetail.self, from: data)
        } catch {
            throw MVError.decoding("\(error)")
        }
    }

    public func catchUpOrders(accountId: UUID, days: Int, dryRun: Bool = false) async throws -> OrderCatchUpResponse {
        try await send(
            path: "/api/orders/catch-up", method: "POST",
            body: try Self.encodeBody(OrderCatchUpRequest(accountId: accountId, days: days, dryRun: dryRun))
        )
    }

    /// Adds a file by hand, optionally to a chosen order. The server answers `202` at once; the
    /// returned status is `pending` until the orders queue has read and placed the file. Any type is
    /// stored, but only some can be read into the order (HEIC cannot: convert to JPEG first); a
    /// `413` means the file or the order's files are too large.
    public func uploadOrderFile(
        data: Data, filename: String, contentType: String, orderId: UUID? = nil
    ) async throws -> OrderFileStatus {
        var parts = [MVMultipartPart(name: "file", data: data, filename: filename, contentType: contentType)]
        if let orderId { parts.append(MVMultipartPart(name: "order_id", data: Data(orderId.uuidString.utf8))) }
        return try await sendMultipart(path: "/api/orders/files", parts: parts)
    }

    public func getOrderFileStatus(fileId: UUID) async throws -> OrderFileStatus {
        try await send(path: "/api/orders/files/\(fileId)")
    }

    public func deleteOrderFile(orderId: UUID, fileId: UUID) async throws {
        try await sendNoContent(path: "/api/orders/\(orderId)/files/\(fileId)", method: "DELETE")
    }

    /// The bytes behind a `downloadUrl` or a code's `imageUrl` -- server paths that already carry
    /// the `/api` prefix, so one call opens any document, mail attachment or file.
    public func getOrderResource(path: String) async throws -> (
        data: Data, contentType: String?, suggestedFilename: String?
    ) {
        try await sendRaw(path: path)
    }

    /// The PNG of a code fact, drawn large enough for a scanner (`scale` is pixels per module).
    public func getOrderCodeImage(code: OrderCodeOut, scale: Int = 8) async throws -> Data {
        try await sendRaw(path: code.imageUrl, query: [URLQueryItem(name: "scale", value: String(scale))]).data
    }
}
