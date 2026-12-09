import SwiftUI
import UniformTypeIdentifiers

/// One thread's content, in the style of a messenger (docs/PLAN.md 8.1, Phase 11 D): the agent's face on top in the
/// middle with its name in a small capsule, bubbles, quiet timestamps, answer buttons with a dashed outline and a
/// capsule for the input. Used by the floating window and by the column on the right.
struct ThreadView: View {
    @ObservedObject var ui: XoolUI
    @ObservedObject var store: AgentStore
    @ObservedObject var runtime: ChatRuntime
    @ObservedObject var models: ModelStore
    @ObservedObject private var voice = VoiceBridge.shared
    let docked: Bool
    @XState private var draft = ""
    @XState private var pending: [Attachment] = []
    @XState private var dropping = false
    @XState private var pasteWatch: Any?
    @FocusState private var typing: Bool

    private var thread: ChatThread? { ui.front.flatMap { store.thread($0) } }
    private var agent: Agent? { thread.flatMap { store.agent($0.agentID) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let thread, let agent {
                messages(thread, agent)
                if let ask = runtime.asking[thread.id] {
                    SiteQuestion(ask: ask, agent: agent, thread: thread.id)
                }
                slashMenu(agent)
                mentionMenu
                voiceNote(thread, agent)
                composer(thread, agent)
            } else {
                Spacer()
            }
        }
        // Docked, it is part of the page's card (no ground of its own).
        .padding(.top, docked ? 4 : 0)
        .background(docked ? Color.clear : Theme.canvas)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
                    .strokeBorder(Theme.focus, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Theme.focus.opacity(0.08))
                    .overlay(Label("Drop to attach", systemImage: "paperclip").font(Theme.label).foregroundStyle(Theme.text))
                    .padding(Theme.Space.s)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { providers in take(providers) }
        .onAppear { typing = true; watchPaste() }
        .onDisappear { if let pasteWatch { NSEvent.removeMonitor(pasteWatch) }; pasteWatch = nil }
        .onChange(of: ui.front) { _, _ in typing = true; discardPending() }
    }

    // MARK: header

    /// The face in the middle, the name in a capsule on its lower edge, the menu on the left, the window's buttons on the right.
    private var header: some View {
        ZStack(alignment: .top) {
            if let agent {
                let live = thread.map { voice.isLive($0.id) } ?? false
                ZStack(alignment: .bottom) {
                    AgentAvatar(color: agent.color, size: 54, thinking: thread.map { runtime.thinking.contains($0.id) || runtime.activity[$0.id] == .thinking } ?? false)
                        .padding(.bottom, 13)
                    HStack(spacing: 5) {
                        if live {
                            Circle().fill(Theme.focus).frame(width: 6, height: 6)
                        }
                        Text(agent.name).font(Theme.label).foregroundStyle(Theme.text).lineLimit(1)
                    }
                    .padding(.horizontal, 11).frame(height: 24)
                    .background(Capsule().fill(Theme.surface))
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(agent.name)\(live ? ", Live is on" : "")")
                }
                .frame(maxWidth: .infinity)
                .help(models.resolve(agent)?.label ?? "No model")
            }
            HStack(alignment: .top) {
                menuButton
                Spacer(minLength: 0)
                windowButtons
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.top, Theme.Space.s)
        .padding(.bottom, Theme.Space.xs)
        .frame(height: 86)
    }

    private var menuButton: some View {
        Menu {
            if let agent {
                Button("New thread") { ui.openAgent(agent.id, fresh: true) }
                let recent = store.threads(of: agent.id).filter { $0.id != thread?.id && !$0.messages.isEmpty }.prefix(6)
                if !recent.isEmpty {
                    Divider()
                    ForEach(Array(recent)) { t in Button(t.title) { ui.openThread(t.id) } }
                }
                Divider()
                Button("All agents") { ui.toggleAgents() }
                Button("Choose a model…") { ui.showModels = true }
            }
        } label: {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.raised))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Threads and agents")
        .help("Threads and agents")
    }

    private var windowButtons: some View {
        HStack(spacing: 0) {
            XoolIconButton(symbol: "minus", label: "Minimize thread") {
                withAnimation(Theme.motion(Theme.grow)) { ui.minimized = true }
            }
            XoolIconButton(symbol: docked ? "rectangle.on.rectangle" : "sidebar.right",
                           label: docked ? "Open as floating window" : "Dock as sidebar") { ui.toggleMode() }
            if !docked {
                XoolIconButton(symbol: ui.large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                               label: ui.large ? "Smaller" : "Larger") {
                    withAnimation(Theme.motion(Theme.grow)) { ui.large.toggle() }
                }
            }
            XoolIconButton(symbol: "xmark", label: "Close thread") {
                if let id = ui.front { withAnimation(Theme.motion(Theme.grow)) { ui.close(id) } }
            }
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Theme.raised))
        .frame(height: 32)
    }

    // MARK: messages

    /// The thread as rows: a timestamp where more than ten minutes passed, then the messages, each knowing whether the
    /// one before it is from the same side (a tight gap) or not.
    enum Row: Identifiable {
        case time(Date, UUID)
        case message(ChatMessage, joined: Bool)

        var id: String {
            switch self {
            case .time(_, let id): return "t-\(id)"
            case .message(let m, _): return m.id.uuidString
            }
        }
    }

    static func rows(_ messages: [ChatMessage], gap: TimeInterval = 600) -> [Row] {
        var out: [Row] = []
        var previous: ChatMessage?
        for message in messages {
            let stamped = previous == nil || message.date.timeIntervalSince(previous!.date) > gap
            if stamped { out.append(.time(message.date, message.id)) }
            out.append(.message(message, joined: !stamped && previous?.role == message.role))
            previous = message
        }
        return out
    }

    static func stamp(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(.dateTime.hour().minute())
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    @ViewBuilder
    private func messages(_ thread: ChatThread, _ agent: Agent) -> some View {
        if thread.messages.isEmpty {
            VStack(spacing: Theme.Space.s) {
                Spacer()
                Text("Ask \(agent.name) something").font(Theme.heading).foregroundStyle(Theme.text)
                ForEach(starters(agent), id: \.self) { text in
                    ChipButton(text: text) { if text.hasPrefix("/") { draft = text + " "; typing = true } else { voice.typed(text, in: thread.id) } }
                }
                liveBubble(thread)
                Spacer()
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Self.rows(thread.messages)) { row in
                            switch row {
                            case .time(let date, _):
                                Text(Self.stamp(date)).font(Theme.caption).foregroundStyle(Theme.textMuted)
                                    .frame(maxWidth: .infinity).padding(.vertical, Theme.Space.m)
                            case .message(let message, let joined):
                                bubble(message, agent, thread: thread)
                                    .padding(.top, joined ? 3 : Theme.Space.s)
                                    .id(message.id)
                            }
                        }
                        liveBubble(thread).padding(.top, Theme.Space.s)
                    }
                    .padding(.horizontal, Theme.Space.m).padding(.bottom, Theme.Space.s)
                }
                .onChange(of: thread.messages.last?.text) { _, _ in
                    if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: thread.messages.count) { _, _ in
                    if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: voice.partial) { _, _ in proxy.scrollTo("live-bubble", anchor: .bottom) }
                .onChange(of: voice.hearing) { _, _ in proxy.scrollTo("live-bubble", anchor: .bottom) }
                .onAppear { if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }

    /// What you are saying right now, as you say it: it becomes your message at the end of the sentence.
    @ViewBuilder
    private func liveBubble(_ thread: ChatThread) -> some View {
        if voice.isLive(thread.id), voice.hearing || !(voice.partial ?? "").isEmpty {
            let words = voice.partial ?? ""
            HStack(spacing: 6) {
                Image(systemName: "waveform").font(.system(size: 11)).foregroundStyle(Theme.focus)
                Text(words.isEmpty ? "…" : words).font(Theme.body).foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).strokeBorder(Theme.focus.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .padding(.leading, 44)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .id("live-bubble")
            .accessibilityLabel("You are saying: \(words)")
        }
    }

    static let starters = ["What can you help me with?", "Explain this like I'm new to it", "Draft a short reply for me"]

    /// Three suggestions: the agent's own skills first.
    private func starters(_ agent: Agent) -> [String] {
        let skills = SkillStore.shared.skills(for: agent).prefix(3).map { "/" + $0.name }
        return Array((skills + Self.starters).prefix(3))
    }

    // MARK: skills

    /// `/` at the start of the input: the agent's skills, narrowed as you type.
    @ViewBuilder
    private func slashMenu(_ agent: Agent) -> some View {
        if draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) {
            let typed = Skill.slug(String(draft.dropFirst()))
            let found = SkillStore.shared.skills(for: agent).filter { typed.isEmpty || $0.name.hasPrefix(typed) }
            VStack(alignment: .leading, spacing: 0) {
                if found.isEmpty {
                    Text(SkillStore.shared.skills(for: agent).isEmpty ? "No skills on this agent yet. Add some when you edit it." : "No skill starts with that.")
                        .font(Theme.small).foregroundStyle(Theme.textMuted).padding(Theme.Space.s)
                }
                ForEach(found.prefix(6)) { skill in
                    XoolButton(action: { draft = "/" + skill.name + " "; typing = true }) {
                        HStack(spacing: Theme.Space.s) {
                            Text("/" + skill.name).font(Theme.label).foregroundStyle(Theme.text)
                            Text(skill.description).font(Theme.small).foregroundStyle(Theme.textMuted).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityLabel("Skill \(skill.name). \(skill.description)")
                }
            }
            .padding(Theme.Space.xs)
            .background(Theme.surface)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        }
    }

    // MARK: mentions

    /// The word being typed at the end of the input, if it starts with `@`.
    private var mentioning: String? {
        guard let at = draft.lastIndex(of: "@") else { return nil }
        if at != draft.startIndex, !draft[draft.index(before: at)].isWhitespace { return nil }
        let word = draft[draft.index(after: at)...]
        return word.contains("\n") || word.contains("](") ? nil : String(word)
    }

    /// `@` in the input: entries of the Brain, narrowed as you type; one
    /// picked is put in the message as a link the agent can read.
    @ViewBuilder
    private var mentionMenu: some View {
        if let typed = mentioning {
            let found = typed.isEmpty ? Array(BrainStore.shared.items.filter { $0.kind != .bookmark }.prefix(6))
                : BrainStore.shared.db.titles(matching: typed, limit: 6)
            VStack(alignment: .leading, spacing: 0) {
                if found.isEmpty {
                    Text(BrainStore.shared.items.isEmpty ? "The Brain is empty. Drop files on “Brain” in the sidebar." : "No Brain entry has that in its title.")
                        .font(Theme.small).foregroundStyle(Theme.textMuted).padding(Theme.Space.s)
                }
                ForEach(found) { entry in
                    XoolButton(action: { mention(entry) }) {
                        HStack(spacing: Theme.Space.s) {
                            Image(systemName: entry.kind.symbol).font(.system(size: 11)).foregroundStyle(Theme.textMuted).frame(width: 14)
                            Text(entry.title).font(Theme.label).foregroundStyle(Theme.text).lineLimit(1)
                            Text(entry.kind.one).font(Theme.small).foregroundStyle(Theme.textMuted)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityLabel("Mention \(entry.kind.one) \(entry.title)")
                }
            }
            .padding(Theme.Space.xs)
            .background(Theme.surface)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        }
    }

    private func mention(_ entry: BrainItem) {
        guard let at = draft.lastIndex(of: "@") else { return }
        let name = entry.title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        draft = String(draft[..<at]) + "[@\(name)](\(entry.address)) "
        typing = true
    }

    // MARK: bubbles

    @ViewBuilder
    private func bubble(_ message: ChatMessage, _ agent: Agent, thread: ChatThread) -> some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 4) {
                if let attached = message.attachments, !attached.isEmpty {
                    AttachmentStrip(attachments: attached, thread: thread.id)
                }
                if !message.text.isEmpty {
                    BrainText(text: message.text)
                        .font(Theme.body).foregroundStyle(Color.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).fill(Theme.bubbleMine))
                }
            }
            .padding(.leading, 44)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You: \(message.text)")
        } else {
            let parsed = ChipParser.parse(message.text)
            let last = thread.messages.last?.id == message.id
            let empty = message.text.isEmpty && message.failed == nil && message.steps?.isEmpty != false
            VStack(alignment: .leading, spacing: 6) {
                if let steps = message.steps, !steps.isEmpty {
                    StepLog(steps: steps, color: agent.color)
                }
                if !parsed.body.isEmpty {
                    ChatText(text: parsed.body, noEmoji: agent.isMain).font(Theme.body).foregroundStyle(Theme.text).textSelection(.enabled)
                } else if empty {
                    Text("…").font(Theme.body).foregroundStyle(Theme.textMuted)
                }
                if last, !parsed.chips.isEmpty, !runtime.thinking.contains(thread.id) {
                    VStack(spacing: 6) {
                        ForEach(parsed.chips, id: \.self) { chip in
                            ChipButton(text: chip) { voice.typed(chip, in: thread.id) }
                        }
                    }
                    .padding(.top, 2)
                }
                if let note = message.note {
                    Text(note).font(Theme.caption).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                }
                if let failed = message.failed {
                    Label(failed, systemImage: "exclamationmark.triangle")
                        .font(Theme.small).foregroundStyle(Theme.text)
                        .padding(Theme.Space.s)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.hover))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).fill(Theme.raised))
            .padding(.trailing, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(agent.name): \(parsed.body)")
        }
    }

    // MARK: input

    private func composer(_ thread: ChatThread, _ agent: Agent) -> some View {
        let busy = runtime.thinking.contains(thread.id)
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty
        return VStack(spacing: 6) {
            if !pending.isEmpty {
                PendingStrip(attachments: pending, thread: thread.id) { item in
                    AttachmentStore.remove(item, from: thread.id)
                    pending.removeAll { $0.id == item.id }
                }
            }
            HStack(alignment: .center, spacing: 2) {
                plusMenu(thread)
                TextField("Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.font(14))
                    .lineLimit(1...5)
                    .focused($typing)
                    .onSubmit { send(thread) }
                    .padding(.vertical, 8)
                    .accessibilityLabel("Message \(agent.name)")
                if busy {
                    XoolIconButton(symbol: "stop.circle", label: "Stop answering") { runtime.stop(thread.id); voice.interrupt() }
                } else if canSend {
                    Button { send(thread) } label: {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.white)
                            .frame(width: 28, height: 28).background(Circle().fill(Theme.bubbleMine))
                    }
                    .buttonStyle(.plain).xoolFocus(radius: 14) { send(thread) }
                    .accessibilityLabel("Send message")
                    .help("Send")
                } else {
                    micButton(thread, agent)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
                .strokeBorder(typing ? Theme.focus : Theme.line, lineWidth: typing ? 2 : 1))
        }
        .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
    }

    /// "+": a picture, a file, or a picture of the page in front.
    private func plusMenu(_ thread: ChatThread) -> some View {
        Menu {
            Button { choose(images: true, in: thread.id) } label: { Label("Photo or image…", systemImage: "photo") }
            Button { choose(images: false, in: thread.id) } label: { Label("File…", systemImage: "doc") }
            Button { screenshot(in: thread.id) } label: { Label("Screenshot of this page", systemImage: "camera.viewfinder") }
        } label: {
            Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.textMuted)
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Attach")
        .help("Attach a picture or a file")
    }

    // MARK: attachments

    private func choose(images: Bool, in thread: UUID) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if images { panel.allowedContentTypes = [.image] }
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        add(files: panel.urls, to: thread)
    }

    private func screenshot(in thread: UUID) {
        let browser = Browsers.frontBrowser
        guard let web = browser.tabs.first(where: { $0.id == browser.activeID })?.web else { return }
        PageHands.snapshot(web, width: 1280) { result in
            guard case .success(let rep) = result, let png = rep.representation(using: .png, properties: [:]),
                  let image = NSImage(data: png) else { return }
            let host = web.url?.host?.replacingOccurrences(of: "www.", with: "") ?? "page"
            if let item = AttachmentStore.add(image: image, named: "Screenshot of \(host)", to: thread) { pending.append(item) }
        }
    }

    private func add(files urls: [URL], to thread: UUID) {
        Task { @MainActor in
            for url in urls {
                if let item = await AttachmentStore.add(file: url, to: thread) { pending.append(item) }
            }
            typing = true
        }
    }

    private func take(_ providers: [NSItemProvider]) -> Bool {
        guard let thread else { return false }
        var taken = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                taken = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in add(files: [url], to: thread.id) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                taken = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let image = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if let item = AttachmentStore.add(image: image, named: "Dropped picture", to: thread.id) { pending.append(item) }
                    }
                }
            }
        }
        return taken
    }

    /// ⌘V with a picture or a file on the pasteboard (and no text) attaches it; text pastes as always.
    private func watchPaste() {
        guard pasteWatch == nil else { return }
        pasteWatch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v", typing, let thread = self.thread else { return event }
            let board = NSPasteboard.general
            let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            if !files.isEmpty { add(files: files, to: thread.id); return nil }
            if board.string(forType: .string) == nil, let image = NSImage(pasteboard: board),
               let item = AttachmentStore.add(image: image, named: "Pasted picture", to: thread.id) {
                pending.append(item); return nil
            }
            return event
        }
    }

    private func discardPending() {
        // The thread in front changed: what was lined up for the old one goes with it.
        pending.removeAll()
    }

    // MARK: voice

    /// Live: the waveform turns the open microphone on and off (it no longer dictates into the field). What you say
    /// shows up above as it is spoken and is sent at the end of the sentence.
    @ViewBuilder
    private func micButton(_ thread: ChatThread, _ agent: Agent) -> some View {
        if SidecarEngine.installed {
            LiveButton(thread: thread.id)
        } else {
            DictationButton(deliver: { text in
                draft = draft.isEmpty ? text : draft + (draft.hasSuffix(" ") ? "" : " ") + text
                typing = true
            })
        }
    }

    /// What the voice needs the user to know: loading, no microphone, no setup.
    @ViewBuilder
    private func voiceNote(_ thread: ChatThread, _ agent: Agent) -> some View {
        if let note = voice.notice {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "mic.slash").font(.system(size: 11)).foregroundStyle(Theme.textMuted)
                Text(note.text).font(Theme.small).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let url = note.settings {
                    XoolButton(action: { NSWorkspace.shared.open(url) }) {
                        Text("Open Settings").font(Theme.label).foregroundStyle(Theme.text).padding(.horizontal, Theme.Space.s)
                    }
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Theme.line))
                }
                XoolIconButton(symbol: "xmark", label: "Dismiss") { voice.notice = nil }
            }
            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
            .background(Theme.surface)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        } else if let loading = voice.loading {
            HStack(spacing: Theme.Space.s) {
                ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 14, height: 14)
                Text(loading).font(Theme.small).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
        } else if voice.state != .idle, voice.target == thread.id {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: voice.state == .speaking ? "speaker.wave.2" : voice.state == .listening ? "waveform" : "ellipsis")
                    .font(.system(size: 11)).foregroundStyle(agent.color.solid)
                Text(voice.state == .listening ? (voice.conversing ? "Live. Just talk" : "Listening…") : voice.state == .speaking ? "Speaking. Talk or press a key to interrupt" : "Thinking…")
                    .font(Theme.small).foregroundStyle(Theme.textMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
            .accessibilityElement(children: .combine)
        }
    }

    private func send(_ thread: ChatThread) {
        let text = draft
        let items = pending
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !items.isEmpty else { return }
        draft = ""
        pending = []
        voice.typed(text, in: thread.id, attachments: items)
    }
}

/// An answer the agent offers (or a starter): a dashed outline, the words inside; a click sends them.
struct ChipButton: View {
    let text: String
    let action: () -> Void
    @XState private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(text).font(Theme.body).foregroundStyle(Theme.text)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovering ? Theme.hover : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.textMuted.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .xoolFocus(radius: 14, action: action)
        .accessibilityLabel(text)
        .accessibilityHint("Sends this answer")
    }
}

/// The small floating window, bottom right: 380 × 520, over the page.
struct FloatingThread: View {
    @ObservedObject var ui: XoolUI
    @ObservedObject var store: AgentStore
    @ObservedObject var runtime: ChatRuntime
    @ObservedObject var models: ModelStore

    private var agent: Agent? { ui.front.flatMap { store.thread($0) }.flatMap { store.agent($0.agentID) } }

    var body: some View {
        ThreadView(ui: ui, store: store, runtime: runtime, models: models, docked: false)
            .frame(width: ui.large ? 560 : 380, height: ui.large ? 680 : 520)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                .strokeBorder(agent?.color.solid.opacity(0.7) ?? Theme.line, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
            .padding(Theme.Space.l)
            .transition(Motion.reduced ? .identity
                : .scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
    }
}

/// The same thread as a column on the right, 400 pt, pulled wider or
/// narrower by its left edge. The page moves over instead of being covered.
struct ThreadSidebar: View {
    @ObservedObject var ui: XoolUI
    @ObservedObject var store: AgentStore
    @ObservedObject var runtime: ChatRuntime
    @ObservedObject var models: ModelStore
    @XState private var startWidth: CGFloat?

    var body: some View {
        HStack(spacing: 0) {
            // No hairline: the panel is part of the page's card. The edge is
            // still a handle, a few points wide, to drag the width.
            Color.clear.frame(width: 6)
                .overlay(
                    Color.clear.frame(width: 8).contentShape(Rectangle())
                        .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                if startWidth == nil { startWidth = ui.sidebarWidth }
                                ui.sidebarWidth = min(640, max(320, (startWidth ?? 400) - value.translation.width))
                            }
                            .onEnded { _ in startWidth = nil })
                        .accessibilityLabel("Resize thread sidebar")
                )
            ThreadView(ui: ui, store: store, runtime: runtime, models: models, docked: true)
        }
        .frame(width: ui.sidebarWidth)
        .transition(Motion.reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
    }
}

// MARK: - what the agent does

/// The agent's steps in the thread: "Opens example.com", "Clicks Next", each
/// a line that takes you to the tab it happened in.
struct StepLog: View {
    let steps: [AgentStep]
    let color: AgentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(steps) { step in StepRow(step: step, color: color) }
        }
        .padding(.bottom, 4)
    }
}

struct StepRow: View {
    let step: AgentStep
    let color: AgentColor

    private var symbol: String {
        switch step.kind {
        case .search: return "magnifyingglass"
        case .open: return "arrow.up.right.square"
        case .read: return "doc.text"
        case .click: return "cursorarrow.click"
        case .type: return "keyboard"
        case .wait: return "hourglass"
        case .back: return "chevron.backward"
        case .skill: return "wand.and.stars"
        case .brain: return "brain"
        case .delegate: return "arrow.turn.up.right"
        case .other: return "wrench"
        }
    }

    private var jumps: Bool { step.tab != nil || step.url != nil || step.thread != nil }

    var body: some View {
        XoolButton(radius: Theme.Radius.chip, action: { AgentJump.go(step) }) {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(color.solid).frame(width: 14)
                Text(step.text).font(Theme.small)
                    .foregroundStyle(step.state == .failed ? Theme.textMuted : Theme.text).lineLimit(1)
                Spacer(minLength: 0)
                switch step.state {
                case .running: ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 14, height: 14)
                case .done: Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
                case .failed: Image(systemName: "exclamationmark.circle").font(.system(size: 10)).foregroundStyle(Theme.textMuted)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        }
        .disabled(!jumps)
        .frame(minHeight: 22)
        .help(step.note ?? (jumps ? "Go to this tab" : step.text))
        .accessibilityLabel("\(step.text), \(step.state == .running ? "running" : step.state == .done ? "done" : "failed")")
        .accessibilityHint(jumps ? "Goes to its tab" : "")
    }
}

/// A step's tab, or its page where the tab is gone.
@MainActor
enum AgentJump {
    static func go(_ step: AgentStep) {
        if let thread = step.thread, XoolUI.shared.hasThread(thread) { XoolUI.shared.openThread(thread); return }
        if let id = step.tab {
            for browser in Browsers.all {
                if let tab = browser.tabs.first(where: { $0.id == id }) {
                    browser.window?.makeKeyAndOrderFront(nil)
                    browser.select(tab)
                    return
                }
            }
        }
        if let text = step.url, let url = URL(string: text) {
            if let entry = BrainStore.id(from: url) { BrainStore.shared.show(entry) }
            else if ["http", "https"].contains(url.scheme ?? "") { Browsers.frontBrowser.open(url, foreground: true) }
        }
    }
}

/// "<agent> wants to use example.com": Allow (kept for this agent), only for
/// this run, or Deny. The agent waits for the answer.
struct SiteQuestion: View {
    let ask: SitePermission
    let agent: Agent
    let thread: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                AgentAvatar(color: agent.color, size: 18)
                Text("\(agent.name) wants to use \(ask.host)")
                    .font(Theme.label).foregroundStyle(Theme.text).lineLimit(2)
            }
            Text("It reads and clicks in a tab of its own that you can watch. It never types passwords, cards or codes.")
                .font(Theme.small).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Space.s) {
                XoolButton(action: { AgentRuntime.shared.resolve(thread, .always) }) {
                    Text("Always allow").font(Theme.label).foregroundStyle(Theme.text).padding(.horizontal, Theme.Space.s)
                }
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(agent.color.solid))
                XoolButton(action: { AgentRuntime.shared.resolve(thread, .thisRun) }) {
                    Text("This run only").font(Theme.label).foregroundStyle(Theme.text).padding(.horizontal, Theme.Space.s)
                }
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Theme.line))
                Spacer(minLength: 0)
                XoolButton(action: { AgentRuntime.shared.resolve(thread, .deny) }) {
                    Text("Don't allow").font(Theme.label).foregroundStyle(Theme.textMuted).padding(.horizontal, Theme.Space.s)
                }
            }
        }
        .padding(Theme.Space.m)
        .background(agent.color.bg)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(agent.name) asks to use \(ask.host)")
    }
}
