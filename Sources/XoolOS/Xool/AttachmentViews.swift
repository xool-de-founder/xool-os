import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// Little pictures for the thread: scaled once, kept in memory.
@MainActor
enum Thumbnails {
    private static let cache = NSCache<NSURL, NSImage>()

    static func image(for url: URL, side: CGFloat = 480) -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// Quick Look for an attachment: the system's preview panel, as in Finder.
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLook()
    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { NSWorkspace.shared.open(url); return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 1 }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { url as NSURL? }
    }
}

/// What was sent with a message, in the bubble: pictures as pictures, files as a line.
struct AttachmentStrip: View {
    let attachments: [Attachment]
    let thread: UUID
    var alignment: HorizontalAlignment = .trailing

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            ForEach(attachments) { item in
                let url = AttachmentStore.url(item, in: thread)
                if item.kind == .image {
                    PictureThumb(url: url, name: item.name)
                } else {
                    FileRow(item: item, url: url)
                }
            }
        }
    }
}

struct PictureThumb: View {
    let url: URL
    let name: String
    var side: CGFloat = 200

    var body: some View {
        Button { QuickLook.shared.show(url) } label: {
            Group {
                if let image = Thumbnails.image(for: url) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    ZStack { Theme.raised; Image(systemName: "photo").foregroundStyle(Theme.textMuted) }
                }
            }
            .frame(width: side, height: side * 0.72)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .xoolFocus(radius: 16) { QuickLook.shared.show(url) }
        .accessibilityLabel("Picture \(name). Opens a preview")
        .help(name)
    }
}

struct FileRow: View {
    let item: Attachment
    let url: URL

    var body: some View {
        Button { QuickLook.shared.show(url) } label: {
            HStack(spacing: Theme.Space.s) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data))
                    .resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).font(Theme.label).foregroundStyle(Color.white).lineLimit(1).truncationMode(.middle)
                    Text(item.sizeText + (item.excerpt == nil ? "" : item.clipped ? " · read in part" : " · read"))
                        .font(Theme.caption).foregroundStyle(Color.white.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.s).padding(.vertical, 6)
            .frame(width: 220, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubbleMine))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .xoolFocus(radius: 14) { QuickLook.shared.show(url) }
        .accessibilityLabel("File \(item.name), \(item.sizeText). Opens a preview")
        .help(item.name)
    }
}

/// Above the input: what is about to be sent, with a × on each.
struct PendingStrip: View {
    let attachments: [Attachment]
    let thread: UUID
    let remove: (Attachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                ForEach(attachments) { item in
                    ZStack(alignment: .topTrailing) {
                        thumb(item)
                        Button { remove(item) } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                                .symbolRenderingMode(.palette).foregroundStyle(Theme.text, Theme.raised)
                        }
                        .buttonStyle(.plain)
                        .offset(x: 5, y: -5)
                        .accessibilityLabel("Remove \(item.name)")
                        .help("Remove")
                    }
                    .padding(.top, 6).padding(.trailing, 6)
                }
            }
            .padding(.horizontal, Theme.Space.xs)
        }
    }

    @ViewBuilder
    private func thumb(_ item: Attachment) -> some View {
        let url = AttachmentStore.url(item, in: thread)
        if item.kind == .image, let image = Thumbnails.image(for: url, side: 160) {
            Image(nsImage: image).resizable().scaledToFill().frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Picture \(item.name)")
        } else {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data))
                    .resizable().frame(width: 24, height: 24)
                Text(item.name).font(Theme.small).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110)
            }
            .padding(.horizontal, 8).frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
            .accessibilityLabel("File \(item.name)")
        }
    }
}
