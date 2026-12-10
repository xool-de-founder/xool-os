import XCTest
@testable import XoolOS

/// After Phase 12: what Jarvis shows and says is the answer only. No thinking (qwen4 wrote "Der Nutzer wiederholt
/// die Anfrage …" as its answer), nothing claimed before the tools have done it ("läuft jetzt" before
/// media_play_result), and answer buttons `[[A | B]]` anywhere in a text become buttons, never text or speech.
@MainActor
final class AnswerHygieneTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: 1. thinking stays apart

    private func body(_ provider: AIProvider) throws -> [String: Any] {
        let request = try AIClient.agentRequest(provider, model: "qwen4:35b-a3b-nvfp4", system: "s", turns: [.user("Spiel das erste Video ab.")],
                                                tools: [ToolSpec(name: "media_play_result", detail: "d", parameters: ["type": "object"])], key: "k")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testOllamaThinksInItsOwnField() throws {
        // "none" made qwen4 think in the answer; "low" puts it into `reasoning`.
        XCTAssertEqual(try body(.ollama)["reasoning_effort"] as? String, "low")
        XCTAssertEqual(try body(.lmStudio)["reasoning_effort"] as? String, "none", "LM Studio would write <think> into the answer")
        XCTAssertNil(try body(.openRouter)["reasoning_effort"])
        XCTAssertNil(try body(.openAI)["reasoning_effort"])
    }

    func testThinkingIsNeverPartOfTheAnswer() {
        // How Ollama 0.40 streams with reasoning_effort "low" (recorded from qwen4:35b-a3b-nvfp4).
        let thinking: [String: Any] = ["choices": [["delta": ["role": "assistant", "content": "", "reasoning": "Der Nutzer bittet, das erste Video abzuspielen."]]]]
        let answer: [String: Any] = ["choices": [["delta": ["role": "assistant", "content": "Das Video läuft."]]]]
        XCTAssertEqual(AIClient.piece(.openAI, thinking) ?? "", "")
        XCTAssertEqual(AIClient.piece(.openAI, answer), "Das Video läuft.")
    }

    // MARK: 2. nothing said before the tools

    func testSpokenRoundIsHeldUntilItsEnd() {
        var round = AgentRuntime.RoundText(spoken: true)
        XCTAssertFalse(round.shown)
        XCTAssertNil(round.take("Das erste Video "))
        XCTAssertNil(round.take("läuft jetzt."))
        // The round ended as the answer: all of it, at once.
        XCTAssertEqual(round.final(), "Das erste Video läuft jetzt.")
        XCTAssertNil(round.final(), "given once")
    }

    func testSpokenRoundBeforeToolsIsNeverShown() {
        // The loop calls final() only for a round without tools and without a nudge; a round with tools never
        // hands its text on, so the voice (which reads the thread) never sees it.
        var round = AgentRuntime.RoundText(spoken: true)
        XCTAssertNil(round.take("Das erste Video läuft jetzt."))
        XCTAssertFalse(round.shown)
    }

    func testWrittenRoundStreamsAsBefore() {
        var round = AgentRuntime.RoundText(spoken: false)
        XCTAssertTrue(round.shown)
        XCTAssertEqual(round.take("Ich suche "), "Ich suche ")
        XCTAssertEqual(round.take("das."), "das.")
        XCTAssertNil(round.final(), "already shown")
    }

    func testPromptForbidsClaimsBeforeTools() {
        let prompt = AgentRuntime.systemPrompt(for: AgentStore.shared.jarvis, skills: [], invoked: nil)
        XCTAssertTrue(prompt.contains("Never write that something is done"))
    }

    // MARK: 3. answer buttons anywhere

    func testChipsInTheMiddleBecomeButtons() {
        let parsed = ChipParser.parse("Soll ich das Video abspielen? [[Ja, abspielen | Nein]] Oder suche ich weiter?")
        XCTAssertEqual(parsed.chips, ["Ja, abspielen", "Nein"])
        XCTAssertEqual(parsed.body, "Soll ich das Video abspielen? Oder suche ich weiter?")
        let ownLine = ChipParser.parse("Welches?\n\n[[Erstes | Zweites]]\n\nIch warte.")
        XCTAssertEqual(ownLine.chips, ["Erstes", "Zweites"])
        XCTAssertEqual(ownLine.body, "Welches?\n\nIch warte.")
    }

    func testOnlyTheLastSetCounts() {
        let parsed = ChipParser.parse("Erst [[A | B]] dann\n[[C | D | E]]")
        XCTAssertEqual(parsed.chips, ["C", "D", "E"])
        XCTAssertEqual(parsed.body, "Erst dann")
        // A set with no usable answer doesn't replace an earlier one, and is gone from the text all the same.
        let empty = ChipParser.parse("Frage? [[Ja | Nein]] und [[ ]]")
        XCTAssertEqual(empty.chips, ["Ja", "Nein"])
        XCTAssertEqual(empty.body, "Frage? und")
    }

    func testLinksAndPlainTextStayAsTheyAre() {
        let text = "Siehe [Big Buck Bunny](https://youtube.com/watch?v=1) und [a] [b].  \nZeile"
        XCTAssertEqual(ChipParser.parse(text), ChipParser.Parsed(body: text, chips: []))
    }

    func testHalfWrittenSetIsNotShown() {
        XCTAssertEqual(ChipParser.parse("Soll ich? [[Ja, bit").body, "Soll ich?")
        XCTAssertEqual(ChipParser.parse("Soll ich? [[Ja, bit").chips, [])
    }

    /// The voice reads the thread as it is written, by count (VoiceBridge.pump). Fed a token at a time, a set in the
    /// middle is never read and what follows it is read in full.
    func testSetInTheMiddleIsNeverSpoken() {
        let answer = "Ich habe drei Videos gefunden. Welches soll ich abspielen? [[Das erste | Das zweite]] Sag einfach Bescheid. "
        var chunker = SpeechChunker()
        var consumed = 0
        var said: [String] = []
        var text = ""
        for character in answer {
            text.append(character)
            let speakable = ChipParser.speakable(text)
            XCTAssertGreaterThanOrEqual(speakable.count, consumed, "the speakable text only grows: \(text)")
            if speakable.count > consumed {
                said += chunker.feed(String(speakable.dropFirst(consumed)))
                consumed = speakable.count
            }
        }
        said += chunker.flush()
        let all = said.joined(separator: " ")
        XCTAssertFalse(all.contains("["), all)
        XCTAssertFalse(all.contains("Das erste"), all)
        XCTAssertTrue(all.contains("Welches soll ich abspielen?"), all)
        XCTAssertTrue(all.hasSuffix("Sag einfach Bescheid."), all)
    }
}
