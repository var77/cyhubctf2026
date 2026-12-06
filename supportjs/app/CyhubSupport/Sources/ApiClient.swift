// Cyhub Support -- chat server client (server/index.js).
//
// User endpoints use a bearer token (register/login). Agent endpoints use the
// AGENT_TOKEN, sent as `x-agent-token` to match the reader-bot contract (the
// server's requireAgent accepts either that header or a bearer token).

import Foundation

struct ChatMessage: Decodable {
    let id: String
    let sender: String
    let type: String
    let template: String?
    let text: String?       // interactive card text
    let body: String?       // plain text body
    let animate: Bool?
    let createdAt: Int64?   // epoch millis (display only)
}

struct QueueJob: Decodable {
    let messageId: String
    let convId: String
    let username: String?
    let type: String
    let template: String?
    let text: String?
    let animate: Bool?
}

final class ApiClient {
    let base: URL
    var token: String?          // user bearer
    var agentToken: String?     // x-agent-token

    enum ApiError: Error { case badURL, http(Int, String) }

    init(base: URL, token: String? = nil, agentToken: String? = nil) {
        self.base = base
        self.token = token
        self.agentToken = agentToken
    }

    private func send(_ path: String, method: String = "GET",
                      json: [String: Any]? = nil, agent: Bool = false) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base) else { throw ApiError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if agent, let a = agentToken {
            req.setValue(a, forHTTPHeaderField: "x-agent-token")
        } else if let t = token {
            req.setValue("Bearer \(t)", forHTTPHeaderField: "authorization")
        }
        if let json = json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw ApiError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    // --- user ---------------------------------------------------------
    @discardableResult
    func auth(_ kind: String, username: String, password: String) async throws -> String {
        let data = try await send("/api/\(kind)", method: "POST",
                                   json: ["username": username, "password": password])
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let t = obj?["token"] as? String else { throw ApiError.http(0, "no token") }
        self.token = t
        return t
    }

    struct Me: Decodable { let username: String; let role: String }

    /// GET /api/me -> who am I + my role ("user" or "support"). Uses the bearer.
    func me() async throws -> Me {
        let data = try await send("/api/me")
        return try JSONDecoder().decode(Me.self, from: data)
    }

    func messages() async throws -> [ChatMessage] {
        let data = try await send("/api/messages")
        return try JSONDecoder().decode([String: [ChatMessage]].self, from: data)["messages"] ?? []
    }

    func sendText(_ body: String) async throws {
        _ = try await send("/api/messages", method: "POST",
                           json: ["type": "text", "body": body])
    }

    func sendCard(text: String, animate: Bool) async throws {
        _ = try await send("/api/messages", method: "POST",
                           json: ["type": "interactive", "template": "animate-text",
                                  "text": text, "animate": animate])
    }

    // --- agent (reader bot / manual inbox) ----------------------------
    struct Conversation: Decodable { let username: String?; let messages: [ChatMessage] }

    struct ConversationSummary: Decodable {
        let convId: String
        let username: String
        let messageCount: Int?
        let unread: Int?
        let lastAt: Int64?
        let lastSender: String?
        let lastType: String?
        let lastPreview: String?
    }

    func agentConversation(_ convId: String) async throws -> Conversation {
        let data = try await send("/api/agent/conversation/\(convId)", agent: true)
        return try JSONDecoder().decode(Conversation.self, from: data)
    }

    func agentConversations() async throws -> [ConversationSummary] {
        let data = try await send("/api/agent/conversations", agent: true)
        return try JSONDecoder().decode([String: [ConversationSummary]].self,
                                        from: data)["conversations"] ?? []
    }

    func agentReply(convId: String, body: String) async throws {
        _ = try await send("/api/agent/reply", method: "POST",
                           json: ["convId": convId, "body": body], agent: true)
    }

    func agentQueue(limit: Int = 20) async throws -> [QueueJob] {
        let data = try await send("/api/agent/queue?limit=\(limit)", agent: true)
        return try JSONDecoder().decode([String: [QueueJob]].self, from: data)["jobs"] ?? []
    }

    func agentViewed(messageId: String, status: String = "viewed") async throws {
        _ = try await send("/api/agent/viewed", method: "POST",
                           json: ["messageId": messageId, "status": status], agent: true)
    }
}
