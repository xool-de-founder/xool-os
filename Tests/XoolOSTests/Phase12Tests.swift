import AppKit
import Carbon.HIToolbox
import XCTest
@testable import XoolOS

/// Phase 12: the Live shortcut (⌥J, the old ⌥⌘J moved over), the media route and the new browser tools, the small
/// decision model's answer, and (through the voice venv's Python) the echo cancellation and the text echo filter.
@MainActor
final class Phase12Tests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: the Live shortcut

    func testLiveShortcutIsTwoKeys() {
        let key = JarvisKeyChoice.standard
        XCTAssertEqual(key.combo.display, "⌥J")
        XCTAssertFalse(key.combo.command)
        XCTAssertEqual(key.code, UInt16(kVK_ANSI_J))
        XCTAssertEqual(HotKey.modifiers(of: key.combo), UInt32(optionKey))
    }

    func testOldDefaultMovesToTheNewOneButYourOwnKeyStays() {
        XCTAssertEqual(JarvisKeyChoice.previous.combo.display, "⌥⌘J")
        XCTAssertEqual(JarvisKeyChoice.migrated(.previous), .standard)
        XCTAssertEqual(JarvisKeyChoice.migrated(nil), .standard)
        let mine = JarvisKeyChoice(combo: KeyCombo("k", command: false, control: true), code: UInt16(kVK_ANSI_K))
        XCTAssertEqual(JarvisKeyChoice.migrated(mine), mine)
    }

    // MARK: playing a video is always the browser's job

    func testMediaRequestsGetTheBrowserTools() {
        for text in ["Nein, spiel das bitte ab, das erste Video.", "Kannst du das Video pausieren?", "Mach Vollbild", "Starte das Video"] {
            let heard = QuickJudge.judge(text, name: "Jarvis")
            XCTAssertEqual(heard.route, "browser", text)
            XCTAssertTrue(heard.tools, text)
        }
        for text in ["Wie spielt man Schach?", "Was ist die Hauptstadt von Frankreich?"] {
            XCTAssertEqual(QuickJudge.judge(text, name: "Jarvis").route, "wissen", text)
        }
    }

    func testNewToolsAreOffered() {
        let names = AgentTools.specs(skills: []).map(\.name)
        XCTAssertTrue(names.contains("media_play_result"))
        XCTAssertTrue(names.contains("browser_key"))
    }

    func testRefusingToPlayIsNudged() {
        let nudge = AgentRuntime.nudge("Ich kann das Video leider nicht direkt abspielen.", didNothing: true, expectTools: true)
        XCTAssertNotNil(nudge)
        XCTAssertTrue(nudge?.contains("media_play_result") == true)
    }

    // MARK: the small decision model

    func testDecisionReadsTheRoute() {
        let d = DecisionModel.parse(#"{"route":"media","tools":false,"cloud":false}"#)
        XCTAssertEqual(d?.route, "media")
        XCTAssertEqual(d?.needsTools, true, "a route other than wissen needs tools, whatever the small model says about tools")
        let chat = DecisionModel.parse(#"Sure: {"route":"wissen","tools":false,"cloud":false}"#)
        XCTAssertEqual(chat?.route, "wissen")
        XCTAssertEqual(chat?.needsTools, false)
        XCTAssertEqual(DecisionModel.parse(#"{"route":"weird","tools":true}"#)?.route, "")
        XCTAssertNil(DecisionModel.parse("no json"))
        // The old answer without a route still reads.
        XCTAssertEqual(DecisionModel.parse(#"{"tools": true, "cloud": false}"#)?.needsTools, true)
    }

    func testEarlyDecisionMatchesTheFinalSentence() {
        XCTAssertEqual(DecisionModel.key("Spiel das erste Video ab."), DecisionModel.key("spiel das erste Video ab"))
        XCTAssertNotEqual(DecisionModel.key("Spiel das erste"), DecisionModel.key("Spiel das erste Video ab"))
    }

    // MARK: the sidecar: echo cancellation and the text echo filter (Python, the voice venv)

    func testSidecarEchoRules() throws {
        let account = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } } ?? NSHomeDirectory()
        let real = URL(fileURLWithPath: account)
            .appendingPathComponent("Library/Application Support/Xool/voice/venv/bin/python")
        let python = FileManager.default.isExecutableFile(atPath: SidecarEngine.python.path) ? SidecarEngine.python : real
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/voice")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: python.path), "the voice isn't set up on this Mac")
        let process = Process()
        process.executableURL = python
        process.arguments = ["-m", "unittest", "discover", "-s", source.appendingPathComponent("tests").path, "-v"]
        process.environment = ["PYTHONPATH": source.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, output)
        for name in ["test_room_echo_is_taken_out", "test_your_voice_over_it_survives", "test_a_piece_of_jarvis_is_dropped",
                     "test_taking_up_his_words_is_yours", "test_misheard_echo_is_echo", "test_playing_always_needs_the_browser"] {
            XCTAssertTrue(output.contains(name), "\(name) ran")
        }
    }
}
