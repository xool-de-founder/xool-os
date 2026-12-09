import Foundation
import OSLog

// The AI add-on's requests, and nothing else's: a session of its own, with
// no cookies, no cache and nothing remembered, that speaks only to the
// provider chosen — https, or plain http to this Mac alone — and follows no
// redirect, so a key never goes anywhere but the host it was kept for.
// Search lets pages load from anywhere (NSAllowsArbitraryLoads, as a browser
// must), so none of this is left to App Transport Security.
//
// Three ways of writing a request cover every provider: OpenAI's chat
// completions (OpenAI, OpenRouter, Ollama, LM Studio), Anthropic's messages
// and Gemini's generateContent. Each answer comes back a piece at a time, as
// server-sent events, and is handed on as text.
//
// Nothing of a request is logged: not the page, the question, the answer,
// the address with its query or a header. An error says what the provider
// said, with any key it echoed taken out.

struct AIMessage: Equatable {
    enum Role: String { case user, assistant }
    let role: Role
    let text: String
    /// Pictures (JPEG) sent along with a user message, for a model that can see.
    var images: [Data] = []

    /// The message in OpenAI's chat-completions form (also Ollama's and LM Studio's): a plain string, or text and
    /// `image_url` parts with the picture as a data URL.
    var openAIContent: Any {
        guard !images.isEmpty else { return text }
        return [["type": "text", "text": text.isEmpty ? "What do you see?" : text]]
            + images.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] }
    }

    /// Anthropic's form: image blocks with base64 source, then the text.
    var anthropicContent: Any {
        guard !images.isEmpty else { return text }
        return images.map { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]] }
            + [["type": "text", "text": text.isEmpty ? "What do you see?" : text]]
    }

    /// Gemini's parts: text, then `inlineData`.
    var geminiParts: [[String: Any]] {
        [["text": text.isEmpty && !images.isEmpty ? "What do you see?" : text]]
            + images.map { ["inlineData": ["mimeType": "image/jpeg", "data": $0.base64EncodedString()]] }
    }
}

enum AIError: LocalizedError, Equatable {
    case noKey
    case refusedHost
    case http(Int, String)
    case unreadable
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .noKey: return "No key is kept for this provider."
        case .refusedHost: return "That address isn't the provider's."
        case .http(let status, let said): return said.isEmpty ? "The provider answered \(status)." : "\(said) (\(status))"
        case .unreadable: return "The provider's answer couldn't be read."
        case .unreachable(let why): return why
        }
    }
}

final class AIClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = AIClient()

    private static let log = Logger(subsystem: "com.xool.os", category: "AI")

    /// Kept between asks, and made again when the proxy changes: a session
    /// holds the configuration it was born with, so a lazy one would go on
    /// reaching the provider directly for the rest of the run (Proxy.swift).
    var session: URLSession {
        ProxyNetwork.kept("ai") {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 300
            ProxyNetwork.stamp(configuration)
            return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        }
    }

    /// Where a provider's requests may go: its own host, over https, or
    /// this Mac over plain http for the apps that run on it.
    static func allowed(_ url: URL, for provider: AIProvider) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased(),
              url.user == nil, url.password == nil
        else { return false }
        let loopback = host == "127.0.0.1" || host == "::1" || host == "localhost"
        if provider.isLocal || (Store.testing && AIProvider.mock != nil) {
            return (scheme == "http" || scheme == "https") && loopback && host == provider.host
        }
        return scheme == "https" && host == provider.host
    }

    /// A key is sent only by these, and only to the provider's own host.
    /// A redirect — to the same host or not — is refused rather than
    /// followed with the key still on the request.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    // MARK: - asking

    /// The answer to `messages`, a piece at a time. `system` says what the
    /// model is for and how to treat the page (see AIPage.system).
    func stream(_ provider: AIProvider, model: String, system: String, messages: [AIMessage],
                key: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try Self.request(provider, model: model, system: system, messages: messages, key: key)
                    let (bytes, response) = try await session.bytes(for: request, delegate: self)
                    guard let http = response as? HTTPURLResponse else { throw AIError.unreadable }
                    guard (200..<300).contains(http.statusCode) else {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count > 4096 { break }
                        }
                        throw AIError.http(http.statusCode, Self.said(body, hiding: key))
                    }
                    var event = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                            continue
                        }
                        guard line.hasPrefix("data:") else { continue }
                        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if data == "[DONE]" { break }
                        guard let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { continue }
                        if let failure = Self.failure(json, event: event, hiding: key) { throw failure }
                        if let piece = Self.piece(provider.wire, json), !piece.isEmpty { continuation.yield(piece) }
                    }
                    continuation.finish()
                } catch let error as AIError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as URLError {
                    // The address stays out of it: only what went wrong.
                    continuation.finish(throwing: AIError.unreachable(Self.reason(error, provider)))
                } catch {
                    continuation.finish(throwing: AIError.unreadable)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The request as the provider wants it, with the key in a header — never
    /// in the address, which ends up in errors and logs — and only once the
    /// address is known to be the provider's own.
    static func request(_ provider: AIProvider, model: String, system: String, messages: [AIMessage],
                        key: String?) throws -> URLRequest {
        let url: URL
        var body: [String: Any]
        switch provider.wire {
        case .openAI:
            url = provider.base.appendingPathComponent("chat/completions")
            body = [
                "model": model, "stream": true,
                "messages": [["role": "system", "content": system]] + messages.map { ["role": $0.role.rawValue, "content": $0.openAIContent] },
            ]
            // Only providers that keep nothing of the request.
            if provider == .openRouter { body["provider"] = ["zdr": true] }
            // A limit on the answer, for every one: OpenAI's own models take
            // it under its newer name.
            body[provider == .openAI ? "max_completion_tokens" : "max_tokens"] = 2048
            // A thinking model on this Mac (Qwen3.5, gpt-oss) would spend the
            // whole limit on its reasoning and answer nothing: chat answers
            // directly. Models without thinking ignore the field.
            if provider == .ollama || provider == .lmStudio { body["reasoning_effort"] = "none" }
        case .anthropic:
            url = provider.base.appendingPathComponent("messages")
            body = [
                "model": model, "stream": true, "max_tokens": 2048, "system": system,
                "messages": messages.map { ["role": $0.role.rawValue, "content": $0.anthropicContent] },
            ]
        case .gemini:
            // The model's name is part of the path; nothing of the key is.
            let name = model.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? ""
            var parts = URLComponents(url: provider.base.appendingPathComponent("models/\(name):streamGenerateContent"), resolvingAgainstBaseURL: false)
            parts?.queryItems = [URLQueryItem(name: "alt", value: "sse")]
            guard let made = parts?.url else { throw AIError.refusedHost }
            url = made
            body = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": messages.map { ["role": $0.role == .user ? "user" : "model", "parts": $0.geminiParts] },
                "generationConfig": ["maxOutputTokens": 2048],
            ]
        }
        guard allowed(url, for: provider) else { throw AIError.refusedHost }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !provider.isLocal {
            guard let key, !key.isEmpty else { throw AIError.noKey }
            switch provider.wire {
            case .anthropic:
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .gemini:
                request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            case .openAI:
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// OpenRouter's one-time code, and the flow's verifier, for a key of
    /// the account's own (see AISignIn).
    func exchange(code: String, verifier: String) async throws -> String {
        let url = AIProvider.openRouter.base.appendingPathComponent("auth/keys")
        guard Self.allowed(url, for: .openRouter) else { throw AIError.refusedHost }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: self)
        } catch let error as URLError {
            throw AIError.unreachable(Self.reason(error, .openRouter))
        }
        guard let http = response as? HTTPURLResponse else { throw AIError.unreadable }
        guard (200..<300).contains(http.statusCode) else { throw AIError.http(http.statusCode, Self.said(data, hiding: nil)) }
        guard let key = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["key"] as? String,
              !key.isEmpty, key.count < 400
        else { throw AIError.unreadable }
        return key
    }

    /// The models an app on this Mac has, asked only when Settings shows
    /// them. Ollama's "cloud" models, which it runs on ollama.com, are left
    /// out: nothing chosen here leaves this Mac.
    func localModels(_ provider: AIProvider) async -> [String] {
        guard provider.isLocal else { return [] }
        let url = provider == .ollama
            ? provider.base.deletingLastPathComponent().appendingPathComponent("api/tags")
            : provider.base.appendingPathComponent("models")
        guard Self.allowed(url, for: provider) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        guard let (data, response) = try? await session.data(for: request, delegate: self),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        if provider == .ollama {
            return (json["models"] as? [[String: Any]] ?? []).compactMap { model in
                guard let name = model["name"] as? String, model["remote_host"] == nil, model["remote_model"] == nil,
                      !name.hasSuffix("-cloud"), !name.contains(":cloud"), !name.contains("-cloud:")
                else { return nil }
                return name
            }
        }
        return (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    // MARK: - reading

    /// The text in one event, for each way of writing.
    static func piece(_ wire: AIProvider.Wire, _ json: [String: Any]) -> String? {
        switch wire {
        case .openAI:
            let choice = (json["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        case .anthropic:
            guard json["type"] as? String == "content_block_delta",
                  let delta = json["delta"] as? [String: Any], delta["type"] as? String == "text_delta"
            else { return nil }
            return delta["text"] as? String
        case .gemini:
            let candidate = (json["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            // A model that thinks marks those parts; only the answer is shown.
            return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        }
    }

    /// An error sent inside the stream, as Anthropic and OpenRouter do.
    static func failure(_ json: [String: Any], event: String, hiding key: String?) -> AIError? {
        guard event == "error" || json["type"] as? String == "error" || json["error"] != nil else { return nil }
        let error = json["error"] as? [String: Any]
        let said = (error?["message"] as? String) ?? (json["error"] as? String) ?? ""
        return .http((error?["code"] as? Int) ?? 500, scrub(String(said.prefix(300)), hiding: key))
    }

    /// What an error's body says, in a line, with any key taken out: some
    /// providers quote part of a refused key back.
    static func said(_ body: Data, hiding key: String?) -> String {
        let json = try? JSONSerialization.jsonObject(with: body)
        var message = ""
        if let object = json as? [String: Any] {
            let error = object["error"]
            message = (error as? [String: Any])?["message"] as? String ?? (error as? String) ?? (object["message"] as? String) ?? ""
        } else if let list = json as? [[String: Any]], let first = list.first?["error"] as? [String: Any] {
            message = first["message"] as? String ?? ""
        }
        return scrub(String(message.prefix(300)), hiding: key)
    }

    /// Any key out of a text: the one sent, and anything shaped like one.
    static func scrub(_ text: String, hiding key: String?) -> String {
        var text = text
        if let key, key.count >= 8 {
            text = text.replacingOccurrences(of: key, with: "••••")
            // A quoted part of it, as "sk-abc…wxyz" is.
            text = text.replacingOccurrences(of: String(key.prefix(8)), with: "••••")
            text = text.replacingOccurrences(of: String(key.suffix(4)), with: "••••")
        }
        let shapes = [#"sk-[A-Za-z0-9_\-*.]{6,}"#, #"AIza[A-Za-z0-9_\-]{10,}"#, #"AQ\.[A-Za-z0-9_\-]{10,}"#, #"gsk_[A-Za-z0-9]{10,}"#]
        for shape in shapes {
            text = text.replacingOccurrences(of: shape, with: "••••", options: .regularExpression)
        }
        return text
    }

    static func reason(_ error: URLError, _ provider: AIProvider) -> String {
        switch error.code {
        case .cannotConnectToHost where provider.isLocal: return "\(provider.name) isn't running on this Mac."
        case .notConnectedToInternet: return "This Mac is offline."
        case .timedOut: return "\(provider.name) took too long to answer."
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return "The connection to \(provider.name) isn't secure."
        default: return "\(provider.name) couldn't be reached."
        }
    }
}

// MARK: - Checking a provider, and Ollama's own API (Xool OS, Phase 2)

extension AIClient {
    /// What "Test connection" found.
    enum Check: Equatable {
        case ok(String)
        case noKey
        case refused
        case unreachable(String)

        var isOK: Bool { if case .ok = self { return true }; return false }
    }

    /// Asks a provider for its list of models: with the key for a cloud
    /// provider, to its own host only (same rules as a chat request), and
    /// without a key for an app on this Mac.
    func check(_ provider: AIProvider, key: String?) async -> Check {
        if provider == .thisMac { return .ok("Built in") }
        if provider.isLocal {
            let names = await localModels(provider)
            return names.isEmpty ? .unreachable("\(provider.name) isn't running, or has no model yet. Start \(provider.name)")
                                 : .ok("\(names.count) model\(names.count == 1 ? "" : "s")")
        }
        guard let key, !key.isEmpty else { return .noKey }
        let url = provider.base.appendingPathComponent("models")
        guard Self.allowed(url, for: provider) else { return .unreachable(AIError.refusedHost.localizedDescription) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        switch provider.wire {
        case .anthropic:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .openAI: request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await session.data(for: request, delegate: self)
            guard let http = response as? HTTPURLResponse else { return .unreachable("The answer couldn't be read.") }
            switch http.statusCode {
            case 200..<300: return .ok("Key accepted")
            case 401, 403: return .refused
            default:
                let said = Self.said(data, hiding: key)
                return .unreachable(said.isEmpty ? "\(provider.name) answered \(http.statusCode)." : said)
            }
        } catch let error as URLError {
            return .unreachable(Self.reason(error, provider))
        } catch {
            return .unreachable("\(provider.name) couldn't be reached.")
        }
    }

    /// Ollama's own API (not the OpenAI-shaped one): one JSON answer. Only
    /// ever to this Mac.
    func ollama(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 3) async -> [String: Any]? {
        guard let request = Self.ollamaRequest(path, method: method, body: body, timeout: timeout),
              let (data, response) = try? await session.data(for: request, delegate: self),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Ollama's streams are one JSON object per line (a pull's progress).
    func ollamaStream(_ path: String, body: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let request = Self.ollamaRequest(path, method: "POST", body: body, timeout: 3600) else {
                        throw AIError.refusedHost
                    }
                    let (bytes, response) = try await session.bytes(for: request, delegate: self)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw AIError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "")
                    }
                    for try await line in bytes.lines {
                        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                        if let said = json["error"] as? String { throw AIError.http(500, Self.scrub(String(said.prefix(300)), hiding: nil)) }
                        continuation.yield(json)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as URLError {
                    continuation.finish(throwing: AIError.unreachable(Self.reason(error, .ollama)))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func ollamaRequest(_ path: String, method: String, body: [String: Any]?, timeout: TimeInterval) -> URLRequest? {
        let url = AIProvider.ollama.base.deletingLastPathComponent().appendingPathComponent(path)
        guard allowed(url, for: .ollama) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }
}
