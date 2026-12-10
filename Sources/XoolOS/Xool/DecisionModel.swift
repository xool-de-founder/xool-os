import Foundation

/// What the small model made of one input.
struct Decision: Equatable {
    /// Needs the agent's tools (browse, search, files), not just an answer.
    var needsTools = false
    /// Too hard for a local model: worth the cloud, if that is allowed.
    var preferCloud = false
    /// False when the model wasn't asked or didn't answer: the defaults.
    var decided = false
    /// "wissen", "web", "browser", "media" or "brain" (empty: not said).
    var route = ""

    static let standard = Decision()
}

/// A small local model, asked one quick question per input. Anything that
/// goes wrong — no model, Ollama off, too slow, an answer that isn't JSON —
/// is the standard route, silently: a decision is a help, never a gate.
@MainActor
enum DecisionModel {
    nonisolated static let timeout: UInt64 = 4_000_000_000
    /// In Live the decision may cost at most this much before the answer starts (Phase 12 E); it is usually
    /// already there, asked on the live text while you were still speaking (`prefetch`).
    nonisolated static let liveTimeout: UInt64 = 400_000_000

    /// The small model recommended for deciding: measured on 30 German sentences with scripts/decision-bench.py
    /// (29 of 30 routes right, tools or not 30 of 30, 176 ms median warm, M-series Mac; docs/PLAN.md, Stand Phase 12).
    static let recommended = "qwen3.5:2b"
    static let recommendedSize = "2.7 GB"

    /// Kept in step with scripts/decision-bench.py (the measured prompt).
    static let system = """
    You route requests for a voice assistant inside a web browser. Reply with one line of JSON and nothing else:
    {"route": "wissen"|"web"|"browser"|"media"|"brain", "tools": true|false, "cloud": true|false}
    "media": play, pause, stop or show full screen a video or music (also "the first video" of a list).
    "browser": open or operate a web page, a tab, mail or calendar.
    "web": needs current facts from the internet (news, weather, prices, results, opening hours).
    "brain": the user's own notes, files or bookmarks.
    "wissen": general knowledge, explanations or conversation are enough.
    "tools" is true for every route except "wissen". "cloud" is true only for long, hard requests that need deep reasoning or code.
    Examples:
    "Spiel den dritten Clip ab" -> {"route":"media","tools":true,"cloud":false}
    "Pausier mal" -> {"route":"media","tools":true,"cloud":false}
    "Geh auf heise.de" -> {"route":"browser","tools":true,"cloud":false}
    "Such auf Amazon nach Kopfhörern" -> {"route":"browser","tools":true,"cloud":false}
    "Wer hat gestern in der Bundesliga gewonnen?" -> {"route":"web","tools":true,"cloud":false}
    "Gibt es Neuigkeiten von OpenAI?" -> {"route":"web","tools":true,"cloud":false}
    "Was steht in meiner Notiz zum Umzug?" -> {"route":"brain","tools":true,"cloud":false}
    "Danke, super" -> {"route":"wissen","tools":false,"cloud":false}
    "Wie funktioniert Fotosynthese?" -> {"route":"wissen","tools":false,"cloud":false}
    "Magst du Musik?" -> {"route":"wissen","tools":false,"cloud":false}
    """

    /// The model that decides: the Decision role, else the recommended small model if it is there, else the
    /// smallest model Ollama has. Always on this Mac.
    static func model() -> ModelChoice? {
        if let set = ModelRouter.shared.configured(.decision) { return set.isLocal ? set : nil }
        let catalog = OllamaCatalog.shared
        if let hit = catalog.installed.first(where: { $0.name == recommended || $0.name == recommended + ":latest" }) {
            return ModelChoice(provider: AIProvider.ollama.rawValue, model: hit.name)
        }
        return catalog.smallest.map { ModelChoice(provider: AIProvider.ollama.rawValue, model: $0.name) }
    }

    /// Whether the recommended small model is installed (Models › Roles offers it otherwise).
    static var hasRecommended: Bool {
        OllamaCatalog.shared.installed.contains { $0.name == recommended || $0.name == recommended + ":latest" }
    }

    /// Worth asking only when the answer can change the route.
    static var useful: Bool {
        let router = ModelRouter.shared
        return router.allowCloud || (router.configured(.agent) != nil && router.configured(.agent) != router.configured(.chat))
    }

    static func decide(_ text: String, recent: [String] = [], live: Bool = false, timeout: UInt64 = timeout) async -> Decision {
        guard useful || live, let choice = model(), let provider = choice.aiProvider, provider != .thisMac else { return .standard }
        var ask = recent.suffix(2).map { "Earlier: " + String($0.prefix(200)) }.joined(separator: "\n")
        if !ask.isEmpty { ask += "\n" }
        ask += "Request: " + String(text.prefix(1200))
        let stream = AIClient.shared.stream(provider, model: choice.model, system: system,
                                            messages: [AIMessage(role: .user, text: ask)], key: nil)
        let reading = Task { () -> String in
            var said = ""
            do { for try await piece in stream { said += piece; if said.count > 400 { break } } } catch { return "" }
            return said
        }
        let timer = Task { try? await Task.sleep(nanoseconds: timeout); reading.cancel() }
        let started = Date()
        let said = await reading.value
        timer.cancel()
        let result = parse(said) ?? .standard
        if live { VoiceBridge.log("decision: \(result.decided ? result.route : "no answer") in \(Int(Date().timeIntervalSince(started) * 1000)) ms via \(choice.model)") }
        if Store.testing { FileHandle.standardError.write(Data("decision: tools=\(result.needsTools) cloud=\(result.preferCloud) decided=\(result.decided) via=\(choice.model)\n".utf8)) }
        return result
    }

    /// The first {...} in the answer; thinking models wrap it in words.
    static func parse(_ raw: String) -> Decision? {
        guard let open = raw.firstIndex(of: "{"), let close = raw.lastIndex(of: "}"), open < close,
              let json = try? JSONSerialization.jsonObject(with: Data(raw[open...close].utf8)) as? [String: Any],
              json["tools"] is Bool || json["cloud"] is Bool || json["route"] is String
        else { return nil }
        let route = (json["route"] as? String ?? "").lowercased()
        let known = ["wissen", "web", "browser", "media", "brain"].contains(route) ? route : ""
        // A route other than "wissen" needs tools whatever "tools" says (small models contradict themselves).
        let tools = (json["tools"] as? Bool ?? false) || (!known.isEmpty && known != "wissen")
        return Decision(needsTools: tools, preferCloud: json["cloud"] as? Bool ?? false, decided: true, route: known)
    }

    // MARK: Live: asked early, on the live text (Phase 12 E)

    private static var early: (key: String, task: Task<Decision, Never>)?

    /// Words only, lowercased: the final transcript and the last live text usually agree on these.
    nonisolated static func key(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// While you are still speaking: ask about what was said so far, so the answer is there at the end.
    static func prefetch(_ text: String, recent: [String]) {
        let k = key(text)
        guard k.count >= 6, early?.key != k else { return }
        early = (k, Task { @MainActor in await decide(text, recent: recent, live: true, timeout: 1_500_000_000) })
    }

    /// The decision for the finished sentence in Live: the early one when the words are the same, else asked now
    /// within `liveTimeout`. Nil when nothing came in time (then the instant judgement stands).
    static func live(_ text: String, recent: [String]) async -> Decision? {
        let k = key(text)
        let found: Decision
        if let early, early.key == k {
            found = await early.task.value
        } else {
            found = await decide(text, recent: recent, live: true, timeout: liveTimeout)
        }
        early = nil
        return found.decided ? found : nil
    }

    /// Loads the small model before the first sentence (Live on): the first decision is then as quick as the rest.
    static func warm() {
        Task { @MainActor in _ = await decide("Hallo", live: true, timeout: 20_000_000_000) }
    }
}

// MARK: - was I meant? (docs/PLAN.md 9, D)

extension DecisionModel {
    static let addresseeSystem = """
    You listen in on a room where a voice assistant called "{name}" waits. You get one sentence the microphone picked up, \
    and what was said before. Decide whether the sentence is meant for the assistant. Reply with one line of JSON and nothing else:
    {"to_assistant": true|false}
    true: the person asks the assistant something, gives it a task, or follows up on what it just said.
    false: the person talks to someone else in the room or on the phone (a partner, a child, a colleague: "Schatz, …", "Mama, …"), \
    talks to themselves, reads something aloud, or it is the television or a recording.
    Examples:
    "Schatz, kannst du bitte den Tisch decken?" -> false
    "Wie wird das Wetter morgen?" -> true
    "Mama, wo sind meine Schuhe?" -> false
    "Und wie viele Einwohner hat die Stadt?" (after the assistant spoke of Paris) -> true
    "Ich muss gleich noch einkaufen gehen." -> false
    {session}
    """

    /// True: meant for the assistant. False: not. Nil: the small model isn't there or didn't answer in time
    /// (the caller then decides by whether a conversation is open).
    static func addressed(_ text: String, name: String, recent: [String], inSession: Bool, timeout: UInt64 = 1_800_000_000) async -> Bool? {
        // The quickest model there is (the Decision role, else the smallest installed), not the one that answers: under 400 ms.
        guard let choice = model() ?? OllamaCatalog.shared.quickVoice(), let provider = choice.aiProvider, provider != .thisMac else { return nil }
        let system = addresseeSystem
            .replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{session}", with: inSession
                ? "A conversation with the assistant is open right now: short follow-ups and answers are most likely for it."
                : "No conversation is open: without its name, or a clear question or order for an assistant, say false.")
        var ask = recent.suffix(3).map { "Earlier: " + String($0.prefix(160)) }.joined(separator: "\n")
        if !ask.isEmpty { ask += "\n" }
        ask += "Sentence: " + String(text.prefix(400))
        let started = Date()
        let stream = AIClient.shared.stream(provider, model: choice.model, system: system,
                                            messages: [AIMessage(role: .user, text: ask)], key: nil)
        let reading = Task { () -> String in
            var said = ""
            do { for try await piece in stream { said += piece; if said.contains("}") || said.count > 200 { break } } } catch { return "" }
            return said
        }
        let timer = Task { try? await Task.sleep(nanoseconds: timeout); reading.cancel() }
        let said = await reading.value
        timer.cancel()
        var verdict: Bool?
        if let open = said.firstIndex(of: "{"), let close = said.lastIndex(of: "}"), open < close,
           let json = try? JSONSerialization.jsonObject(with: Data(said[open...close].utf8)) as? [String: Any],
           let to = json["to_assistant"] as? Bool { verdict = to }
        VoiceBridge.log("addressee: \"\(text.prefix(60))\" → \(verdict.map { $0 ? "for \(name)" : "not for \(name)" } ?? "unknown") in \(Int(Date().timeIntervalSince(started) * 1000)) ms via \(choice.model)")
        return verdict
    }
}
