import AppKit
import Foundation
import UniformTypeIdentifiers

/// A picture or a file sent along with a message (docs/PLAN.md, Phase 11 E). The file itself is kept in the thread's own
/// folder under Application Support/Xool; nothing leaves the Mac except, for a picture, to a vision model, and, for a
/// cloud model the user chose themself, the same as any message.
struct Attachment: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case image, file }
    var id = UUID()
    var kind: Kind
    var name: String
    var bytes: Int
    /// The file's name inside the thread's folder.
    var stored: String
    /// For a file: its words (PDF, text, code, Office, OCR), clipped to `AttachmentStore.maxExcerpt`.
    var excerpt: String?
    /// The excerpt is only the start of the file.
    var clipped = false

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

enum AttachmentStore {
    /// What a file adds to the question at most (about 6,000 words): the model's window is shared with the chat.
    static let maxExcerpt = 24_000
    /// The longer side of a picture as the model gets it. Larger pictures only cost time.
    static let maxSide: CGFloat = 1568
    /// At most this many pictures go to the model with one message.
    static let maxImages = 4

    static var root: URL { Store.folder.appendingPathComponent("agents/attachments", isDirectory: true) }

    static func folder(_ thread: UUID) -> URL { root.appendingPathComponent(thread.uuidString, isDirectory: true) }

    static func url(_ attachment: Attachment, in thread: UUID) -> URL { folder(thread).appendingPathComponent(attachment.stored) }

    // MARK: adding

    /// Copies a file into the thread's folder and reads what can be read of it.
    static func add(file source: URL, to thread: UUID) async -> Attachment? {
        let type = UTType(filenameExtension: source.pathExtension.lowercased())
        let isImage = type?.conforms(to: .image) ?? false
        guard let stored = copy(source, to: thread) else { return nil }
        let size = (try? FileManager.default.attributesOfItem(atPath: stored.path)[.size] as? Int) ?? 0
        var attachment = Attachment(kind: isImage ? .image : .file, name: source.lastPathComponent, bytes: size, stored: stored.lastPathComponent)
        if !isImage {
            let read = await Ingest.extract(stored)
            let (text, clipped) = clip(read.text)
            attachment.excerpt = text.isEmpty ? nil : text
            attachment.clipped = clipped
        }
        return attachment
    }

    /// A picture that is only in memory (pasted, a screenshot of the page).
    static func add(image: NSImage, named name: String, to thread: UUID) -> Attachment? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let file = unique(name: name.hasSuffix(".png") ? name : name + ".png", in: folder(thread))
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: file)
        } catch { return nil }
        return Attachment(kind: .image, name: file.lastPathComponent, bytes: png.count, stored: file.lastPathComponent)
    }

    static func remove(_ attachment: Attachment, from thread: UUID) {
        try? FileManager.default.removeItem(at: url(attachment, in: thread))
    }

    private static func copy(_ source: URL, to thread: UUID) -> URL? {
        let fm = FileManager.default
        let target = unique(name: source.lastPathComponent, in: folder(thread))
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            return target
        } catch { return nil }
    }

    /// `name`, or `name 2` if the folder has one already.
    static func unique(name: String, in folder: URL) -> URL {
        let fm = FileManager.default
        let clean = name.replacingOccurrences(of: "/", with: "-")
        var url = folder.appendingPathComponent(clean)
        var n = 2
        let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
        while fm.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }

    static func clip(_ text: String, limit: Int = maxExcerpt) -> (String, Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return (trimmed, false) }
        return (String(trimmed.prefix(limit)), true)
    }

    // MARK: for the model

    /// The picture as the model gets it: scaled down to `maxSide` on the longer side, JPEG. Nil if it can't be read.
    static func encodedImage(at url: URL, maxSide: CGFloat = maxSide) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    /// The question with what the attached files say, so a model without any file reader can use them.
    static func prompt(_ text: String, attachments: [Attachment]) -> String {
        var out = text
        for file in attachments where file.kind == .file {
            if let excerpt = file.excerpt {
                out += "\n\n[Attached file “\(file.name)”" + (file.clipped ? ", the start of it" : "") + "]\n" + excerpt
            } else {
                out += "\n\n[Attached file “\(file.name)” (\(file.sizeText)). Its words could not be read.]"
            }
        }
        return out
    }

    /// The thread as the model reads it. Pictures go along as pictures when the model can see (only those of the most
    /// recent message that has any: "what do you see?" works on the last picture sent); otherwise their text, read with
    /// Vision's OCR, takes their place. Off the main thread.
    static func history(_ messages: [ChatMessage], thread: UUID, vision: Bool) async -> [AIMessage] {
        let lastWithImages = messages.lastIndex { $0.role == .user && ($0.attachments ?? []).contains { $0.kind == .image } }
        var out: [AIMessage] = []
        for (index, message) in messages.enumerated() where !message.text.isEmpty || !(message.attachments ?? []).isEmpty {
            guard message.role == .user else { out.append(AIMessage(role: .assistant, text: message.text)); continue }
            let attached = message.attachments ?? []
            var text = prompt(message.text, attachments: attached)
            var images: [Data] = []
            for picture in attached where picture.kind == .image {
                let file = url(picture, in: thread)
                if index == lastWithImages, vision, images.count < maxImages {
                    if let data = encodedImage(at: file) { images.append(data); continue }
                }
                if index == lastWithImages, !vision {
                    let words = await Ingest.ocr(url: file)
                    let (clipped, _) = clip(words, limit: 8_000)
                    text += clipped.isEmpty
                        ? "\n\n[Picture “\(picture.name)”: this model can't see pictures and no text could be read in it.]"
                        : "\n\n[Picture “\(picture.name)”: this model can't see pictures; the text read in it follows]\n" + clipped
                } else {
                    text += "\n\n[Picture “\(picture.name)” was sent earlier.]"
                }
            }
            out.append(AIMessage(role: .user, text: text, images: images))
        }
        return out
    }
}

/// Whether a model can look at pictures: Ollama says so in `/api/show` (`capabilities`), the big cloud providers' chat
/// models all can, and an app that doesn't say gets the text of the picture instead.
@MainActor
enum VisionCheck {
    private static var cache: [String: Bool] = [:]

    static func canSee(_ choice: ModelChoice) async -> Bool {
        guard let provider = choice.aiProvider else { return false }
        switch provider {
        case .openAI, .anthropic, .gemini, .openRouter: return true
        case .lmStudio, .thisMac: return false
        case .ollama:
            if let known = cache[choice.model] { return known }
            let shown = await AIClient.shared.ollama("api/show", method: "POST", body: ["model": choice.model], timeout: 8)
            let caps = (shown?["capabilities"] as? [String]) ?? []
            let answer = capabilities(caps)
            if shown != nil { cache[choice.model] = answer }
            return answer
        }
    }

    /// `capabilities` as /api/show lists them.
    nonisolated static func capabilities(_ list: [String]) -> Bool { list.contains("vision") }
}

// MARK: - quick answers in a question (docs/PLAN.md, Phase 11 D)

/// A question the agent asks with a few clear answers: `[[Yes, both | No, later]]`, meant for the last line. The
/// thread shows the answers as buttons (dashed outline); a click sends the words as the next message. A model also
/// writes them in the middle of a text (Phase 12): wherever they stand they are taken out of the text and never read
/// aloud, and of several sets the last one counts.
enum ChipParser {
    struct Parsed: Equatable {
        var body: String
        var chips: [String]
    }

    static let maxChips = 4
    static let maxLength = 60
    /// A set of answers: `[[` … `]]` on one line, with no brackets inside (a Markdown link is no set).
    static let pattern = #"\[\[([^\[\]\n]*)\]\]"#

    /// The text without any answer set, and the answers of the last set that has any. A set still being written
    /// (`[[Ja, bei`) is left out of the body too, so it never flashes up as text.
    static func parse(_ text: String) -> Parsed {
        let regex = try! NSRegularExpression(pattern: pattern)
        let whole = NSRange(text.startIndex..., in: text)
        var chips: [String] = []
        for match in regex.matches(in: text, range: whole) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let set = text[range].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.count <= maxLength }
            if !set.isEmpty { chips = Array(set.prefix(maxChips)) }
        }
        let body = removingSets(from: text, spaces: true)
        guard body != text else { return Parsed(body: text, chips: chips) }
        // A set alone on its line leaves an empty line behind.
        let tidy = body.replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Parsed(body: tidy, chips: chips)
    }

    /// What may be said aloud while the text is still being written: every set taken out, and nothing from a
    /// half-written `[[` on. It only grows at its end as the text grows (the voice goes on from where it stopped,
    /// by count), so the spaces around a set stay: the voice makes one of them.
    static func speakable(_ text: String) -> String {
        removingSets(from: text, spaces: false)
    }

    /// The text with every finished set taken out (`spaces`: with the spaces before it), cut where a set is still
    /// being written: a `[[` with no `]]` and no line break after it, or a `[` at the very end.
    private static func removingSets(from text: String, spaces: Bool) -> String {
        var out = text.replacingOccurrences(of: (spaces ? #"[ \t]*"# : "") + pattern, with: "", options: .regularExpression)
        if let open = out.range(of: "[[", options: .backwards), !out[open.upperBound...].contains("]]"), !out[open.upperBound...].contains("\n") {
            out = String(out[..<open.lowerBound])
        } else if out.hasSuffix("[") {
            out = String(out.dropLast())
        }
        return out
    }
}
