import AppKit
import XCTest
@testable import XoolOS

/// Phase 11: the answer buttons, pictures and files sent with a message, the thread's rows, the wait before answering,
/// and (through the voice venv's Python) the sidecar's pause logic and its test of its own echo.
@MainActor
final class Phase11Tests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: answer buttons

    func testChipsAreTheLastLineOnly() {
        let parsed = ChipParser.parse("Should I correct both?\n[[Yes, correct both | No, later]]")
        XCTAssertEqual(parsed.body, "Should I correct both?")
        XCTAssertEqual(parsed.chips, ["Yes, correct both", "No, later"])
        // In the middle of a text they are buttons too (Phase 12, AnswerHygieneTests).
        let middle = ChipParser.parse("Look: [[A | B]] and more\nthe end")
        XCTAssertEqual(middle.chips, ["A", "B"])
        XCTAssertEqual(middle.body, "Look: and more\nthe end")
    }

    func testChipsAreLimitedAndTrimmed() {
        let many = ChipParser.parse("Which?\n[[ one |two| three | four | five ]]")
        XCTAssertEqual(many.chips, ["one", "two", "three", "four"])
        let long = ChipParser.parse("x\n[[" + String(repeating: "a", count: 80) + " | ok]]")
        XCTAssertEqual(long.chips, ["ok"], "an answer that is a paragraph is not a button")
        XCTAssertEqual(ChipParser.parse("[[]]").chips, [])
        XCTAssertEqual(ChipParser.parse("Trailing blank lines\n[[Yes | No]]\n\n").chips, ["Yes", "No"])
        XCTAssertEqual(ChipParser.parse("").body, "")
    }

    func testButtonsAreNeverReadAloud() {
        XCTAssertEqual(ChipParser.speakable("Soll ich das ändern? [[Ja | Nein]]"), "Soll ich das ändern? ")
        XCTAssertEqual(ChipParser.speakable("Soll ich das ändern? [[Ja, bei"), "Soll ich das ändern? ", "half written")
        XCTAssertEqual(ChipParser.speakable("Soll ich das ändern? ["), "Soll ich das ändern? ")
        XCTAssertEqual(ChipParser.speakable("Eine [normale] Antwort."), "Eine [normale] Antwort.")
    }

    // MARK: the thread's rows

    func testTimestampsAppearAfterTenMinutes() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func message(_ role: ChatMessage.Role, _ at: TimeInterval) -> ChatMessage { ChatMessage(role: role, text: "x", date: t0.addingTimeInterval(at)) }
        let rows = ThreadView.rows([message(.user, 0), message(.assistant, 20), message(.assistant, 30), message(.user, 31), message(.assistant, 1_000)])
        var shape = ""
        for row in rows {
            switch row {
            case .time: shape += "T"
            case .message(let m, let joined): shape += (m.role == .user ? "u" : "a") + (joined ? "+" : "")
            }
        }
        // time, you; answer, a second answer joined to it, you; (nothing for 16 minutes) time, answer
        XCTAssertEqual(shape, "Tua" + "a+" + "u" + "Ta")
    }

    func testStampShowsTheDayOnlyWhenItIsNotToday() {
        let now = Date()
        XCTAssertFalse(ThreadView.stamp(now, now: now).contains(","))
        let old = ThreadView.stamp(now.addingTimeInterval(-3 * 86_400), now: now)
        XCTAssertGreaterThan(old.count, ThreadView.stamp(now, now: now).count)
    }

    // MARK: pictures and files for the model

    private func picture(width: Int, height: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return image
    }

    func testPicturesAreScaledAndMadeJPEG() throws {
        let thread = UUID()
        defer { try? FileManager.default.removeItem(at: AttachmentStore.folder(thread)) }
        let big = picture(width: 3_600, height: 2_000)
        let item = try XCTUnwrap(AttachmentStore.add(image: big, named: "big", to: thread))
        XCTAssertEqual(item.kind, .image)
        XCTAssertEqual(item.name, "big.png")
        let data = try XCTUnwrap(AttachmentStore.encodedImage(at: AttachmentStore.url(item, in: thread)))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8], "JPEG")
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertLessThanOrEqual(max(rep.pixelsWide, rep.pixelsHigh), Int(AttachmentStore.maxSide))
        XCTAssertGreaterThan(rep.pixelsWide, rep.pixelsHigh)
        let tiny = try XCTUnwrap(AttachmentStore.add(image: picture(width: 40, height: 30), named: "tiny", to: thread))
        let small = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(AttachmentStore.encodedImage(at: AttachmentStore.url(tiny, in: thread)))))
        XCTAssertLessThanOrEqual(small.pixelsWide, 40 * 2, "a small picture isn't blown up")
    }

    func testTheSameNameTwiceKeepsBothFiles() throws {
        let thread = UUID()
        defer { try? FileManager.default.removeItem(at: AttachmentStore.folder(thread)) }
        let a = try XCTUnwrap(AttachmentStore.add(image: picture(width: 10, height: 10), named: "shot", to: thread))
        let b = try XCTUnwrap(AttachmentStore.add(image: picture(width: 10, height: 10), named: "shot", to: thread))
        XCTAssertNotEqual(a.stored, b.stored)
        XCTAssertEqual(b.stored, "shot 2.png")
    }

    func testRequestsCarryThePictureInEachProvidersForm() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        let message = AIMessage(role: .user, text: "What is this?", images: [jpeg])
        // OpenAI form (also Ollama and LM Studio): text part, then image_url with a data URL.
        let parts = try XCTUnwrap(message.openAIContent as? [[String: Any]])
        XCTAssertEqual(parts[0]["type"] as? String, "text")
        let url = (parts[1]["image_url"] as? [String: Any])?["url"] as? String
        XCTAssertEqual(url, "data:image/jpeg;base64," + jpeg.base64EncodedString())
        // Anthropic: an image block with a base64 source, then the text.
        let blocks = try XCTUnwrap(message.anthropicContent as? [[String: Any]])
        XCTAssertEqual(blocks[0]["type"] as? String, "image")
        let source = try XCTUnwrap(blocks[0]["source"] as? [String: Any])
        XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
        XCTAssertEqual(source["data"] as? String, jpeg.base64EncodedString())
        XCTAssertEqual(blocks[1]["text"] as? String, "What is this?")
        // Gemini: inlineData.
        let gemini = message.geminiParts
        XCTAssertEqual((gemini[1]["inlineData"] as? [String: Any])?["mimeType"] as? String, "image/jpeg")
        // No picture: a plain string, as before.
        XCTAssertEqual(AIMessage(role: .user, text: "hi").openAIContent as? String, "hi")
        XCTAssertEqual(AIMessage(role: .user, text: "hi").anthropicContent as? String, "hi")
    }

    func testTheWholeRequestToOllamaHasThePicture() throws {
        let message = AIMessage(role: .user, text: "", images: [Data([1, 2, 3])])
        let request = try AIClient.request(.ollama, model: "qwen4:35b-a3b-nvfp4", system: "s", messages: [message], key: nil)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["text"] as? String, "What do you see?", "a picture alone still asks something")
        XCTAssertNotNil(content[1]["image_url"])
    }

    func testAnAgentTurnWithAPictureReachesTheTools() throws {
        let request = try AIClient.agentRequest(.ollama, model: "m", system: "s",
                                                turns: [.picture("Look", [Data([9])]), .assistant("ok", [])], tools: [], key: nil)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertNotNil((messages[1]["content"] as? [[String: Any]])?.last?["image_url"])
    }

    func testFilesGoToTheModelAsText() {
        let file = Attachment(kind: .file, name: "notes.md", bytes: 1_200, stored: "notes.md", excerpt: "# Plan\nBuy milk", clipped: false)
        let long = Attachment(kind: .file, name: "big.txt", bytes: 900_000, stored: "big.txt", excerpt: "start", clipped: true)
        let unread = Attachment(kind: .file, name: "x.bin", bytes: 10, stored: "x.bin")
        let text = AttachmentStore.prompt("Summarize", attachments: [file, long, unread])
        XCTAssertTrue(text.hasPrefix("Summarize"))
        XCTAssertTrue(text.contains("[Attached file “notes.md”]\n# Plan\nBuy milk"))
        XCTAssertTrue(text.contains("“big.txt”, the start of it]"), "a shortened file says so")
        XCTAssertTrue(text.contains("could not be read"))
    }

    func testClippingKeepsTheStartAndSaysSo() {
        let (short, clippedShort) = AttachmentStore.clip("  hello  ")
        XCTAssertEqual(short, "hello")
        XCTAssertFalse(clippedShort)
        let (cut, clipped) = AttachmentStore.clip(String(repeating: "a", count: 50_000))
        XCTAssertEqual(cut.count, AttachmentStore.maxExcerpt)
        XCTAssertTrue(clipped)
    }

    func testOnlyTheLastPictureGoesAlongAsAPicture() async throws {
        let thread = UUID()
        defer { try? FileManager.default.removeItem(at: AttachmentStore.folder(thread)) }
        let first = try XCTUnwrap(AttachmentStore.add(image: picture(width: 64, height: 64), named: "first", to: thread))
        let second = try XCTUnwrap(AttachmentStore.add(image: picture(width: 64, height: 64), named: "second", to: thread))
        var one = ChatMessage(role: .user, text: "See", attachments: nil); one.attachments = [first]
        var two = ChatMessage(role: .user, text: "And this", attachments: nil); two.attachments = [second]
        let messages = [one, ChatMessage(role: .assistant, text: "A teal square."), two, ChatMessage(role: .assistant, text: "Also teal."),
                        ChatMessage(role: .user, text: "What do you see in the picture?")]
        let sees = await AttachmentStore.history(messages, thread: thread, vision: true)
        XCTAssertEqual(sees.map(\.images.count), [0, 0, 1, 0, 0])
        XCTAssertTrue(sees[0].text.contains("sent earlier"))
        // A model that can't see gets words instead of the picture (and nothing goes as an image).
        let blind = await AttachmentStore.history(messages, thread: thread, vision: false)
        XCTAssertEqual(blind.flatMap(\.images).count, 0)
        XCTAssertTrue(blind[2].text.contains("can't see pictures"))
    }

    func testVisionIsReadFromOllamasCapabilities() {
        XCTAssertTrue(VisionCheck.capabilities(["completion", "vision", "tools", "thinking"]))
        XCTAssertFalse(VisionCheck.capabilities(["completion", "tools"]))
        XCTAssertFalse(VisionCheck.capabilities([]))
    }

    // MARK: waiting before an answer

    func testTheWaitIsShortNormalOrLong() {
        XCTAssertEqual(VoiceWait.normal.seconds, 0.9)
        XCTAssertLessThan(VoiceWait.short.seconds, VoiceWait.normal.seconds)
        XCTAssertGreaterThan(VoiceWait.long.seconds, VoiceWait.normal.seconds)
        XCTAssertEqual(VoiceWait(rawValue: "nonsense") ?? .normal, .normal)
    }

    func testTheQuickModelForTheVoiceIsQwen4WhenInstalled() {
        XCTAssertEqual(OllamaCatalog.voicePreference.first, "qwen4:35b-a3b")
    }

    // MARK: the sidecar's rules (Python, the voice venv)

    /// `dialog.py`: the adaptive pause (open endings wait twice as long, a question less) and the comparison of what
    /// the microphone hears with what the voice is saying (its own echo, "mhm", a real interruption).
    func testSidecarDialogRules() throws {
        // A test run may see a home of its own: the user's real voice folder as a second place to look.
        // (HOME points into /tmp then, so the user database says where the real one is.)
        let account = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } } ?? NSHomeDirectory()
        let real = URL(fileURLWithPath: account)
            .appendingPathComponent("Library/Application Support/Xool/voice/venv/bin/python")
        let python = FileManager.default.isExecutableFile(atPath: SidecarEngine.python.path) ? SidecarEngine.python : real
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/voice")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "the voice isn't set up on this Mac")
        let process = Process()
        process.executableURL = python
        process.arguments = ["-m", "unittest", "discover", "-s", source.appendingPathComponent("tests").path]
        process.environment = ["PYTHONPATH": source.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("OK"), output)
    }
}

// MARK: the offer after a quiet

@MainActor
final class Phase11ThinkerTests: XCTestCase {
    /// "**SUGGESTION:** …" leaves Markdown behind; what is said has none of it.
    func testSpokenSuggestionHasNoMarkdown() {
        XCTAssertEqual(Thinker.spokenLine("** Soll ich dir die Öffnungszeiten heraussuchen?"), "Soll ich dir die Öffnungszeiten heraussuchen?")
        XCTAssertEqual(Thinker.spokenLine(" „Ich kann dir eine _Route_ planen.“ "), "Ich kann dir eine Route planen.")
        XCTAssertEqual(Thinker.spokenLine("-"), "-")
    }
}

// MARK: who answers aloud

@MainActor
final class Phase11VoiceRouteTests: XCTestCase {
    /// An agent's own model answers aloud too, not the bar's (Jarvis set to Qwen 4 spoke with qwen3.5).
    func testOwnModelAnswersAloud() {
        let own = ModelChoice(provider: AIProvider.ollama.rawValue, model: "qwen4:35b-a3b-nvfp4")
        let agent = Agent(name: "Jarvis", color: AgentColor.allCases[0], instructions: "", model: own)
        XCTAssertEqual(ModelRouter.shared.route(.standard, agent: agent, spoken: true)?.primary, own)
        XCTAssertEqual(ModelRouter.shared.route(.standard, agent: agent, spoken: false)?.primary, own)
    }
}

// MARK: a busy model is not an off one

@MainActor
final class Phase11BusyTests: XCTestCase {
    /// A minute without an answer (Ollama busy with another app) says so, instead of "isn't running".
    func testTimeoutIsNotOff() {
        let slow = AIError.unreachable(AIClient.reason(URLError(.timedOut), .ollama))
        XCTAssertTrue(ChatRuntime.explain(slow, provider: .ollama).contains("took too long"))
        let off = AIError.unreachable(AIClient.reason(URLError(.cannotConnectToHost), .ollama))
        XCTAssertTrue(ChatRuntime.explain(off, provider: .ollama).contains("isn't running"))
    }
}
