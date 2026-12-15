import AppKit
import CoreText
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// File › Image › Add Watermark: white or black text, or a logo, in a
/// photo's bottom-right corner. `Convert.image(_:to:ext:mark:)` writes
/// the copy.
nonisolated enum Watermark: Sendable, Equatable {
    /// `size` is the text height as a share of the photo's short side.
    case text(String, white: Bool, size: Double = Watermark.medium)
    case image(URL)

    static let medium = 0.06
    /// The sheet's Size choices.
    static let sizes: [(name: String, size: Double)] = [
        ("Small", 0.03), ("Medium", medium), ("Large", 0.1),
        ("Extra Large", 0.15),
    ]

    /// The photo's own format when Convert can write it (keeping its
    /// extension's spelling, such as `.JPG`), else JPEG: RAW, GIF…
    static func format(for item: FileItem) -> (type: UTType, ext: String) {
        guard let f = Convert.formats.first(where: {
            item.type?.conforms(to: $0.type) == true
        }) else { return (.jpeg, "jpg") }
        let ext = (item.name as NSString).pathExtension
        return (f.type, ext.isEmpty ? f.ext : ext)
    }

    /// `img` with the mark in its bottom-right corner at 60% opacity,
    /// sized to the photo so it looks alike at any resolution.
    // shortcut: text too long for the photo runs off its left edge;
    // shrink it to fit if people stamp whole sentences.
    func draw(on img: CGImage) throws -> CGImage {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let side = min(w, h), margin = side * 0.03
        func context(_ space: CGColorSpace?) -> CGContext? {
            space.flatMap {
                CGContext(data: nil, width: img.width, height: img.height,
                          bitsPerComponent: 8, bytesPerRow: 0, space: $0,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast
                              .rawValue)
            }
        }
        // The photo's own colour space, unless it can't be drawn into.
        guard let ctx = context(img.colorSpace)
            ?? context(CGColorSpace(name: CGColorSpace.sRGB))
        else { throw CocoaError(.fileWriteUnknown) }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setAlpha(0.6)
        switch self {
        case let .text(text, white, share):
            let size = max(side * share, 16)
            let font = CTFontCreateUIFontForLanguage(
                .emphasizedSystem, size, nil)
                ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [
                    .init(kCTFontAttributeName as String): font,
                    .init(kCTForegroundColorAttributeName as String):
                        CGColor(gray: white ? 1 : 0, alpha: 1),
                ]))
            var descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, nil, &descent, nil)
            ctx.textPosition = CGPoint(x: w - margin - width,
                                       y: margin + descent)
            CTLineDraw(line, ctx)
        case let .image(url):
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let logo = CGImageSourceCreateImageAtIndex(src, 0, nil)
            else {
                throw CocoaError(.fileReadCorruptFile,
                                 userInfo: [NSURLErrorKey: url])
            }
            // Fits a box 15% of the photo's width and height.
            let lw = CGFloat(logo.width), lh = CGFloat(logo.height)
            let scale = min(w * 0.15 / lw, h * 0.15 / lh)
            ctx.interpolationQuality = .high
            ctx.draw(logo, in: CGRect(x: w - margin - lw * scale, y: margin,
                                      width: lw * scale, height: lh * scale))
        }
        guard let out = ctx.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return out
    }
}

/// The Add Watermark sheet. Filer remembers the choice, text and logo.
struct WatermarkSheet: View {
    @AppStorage("watermarkMode") private var mode = 0  // white, black, logo
    @AppStorage("watermarkText") private var text = ""
    @AppStorage("watermarkLogo") private var logo = ""  // a path
    @AppStorage("watermarkSize") private var size = Watermark.medium
    let done: (Watermark?) -> Void

    private var mark: Watermark? {
        if mode == 2 {
            return logo.isEmpty ? nil : .image(URL(fileURLWithPath: logo))
        }
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : .text(t, white: mode == 0, size: size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Watermark").font(.headline)
            Picker("Mark:", selection: $mode) {
                Text("White text").tag(0)
                Text("Black text").tag(1)
                Text("Image").tag(2)
            }
            if mode == 2 {
                HStack {
                    Text(logo.isEmpty ? "No logo chosen"
                         : (logo as NSString).lastPathComponent)
                        .foregroundStyle(logo.isEmpty ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose Logo…", action: chooseLogo)
                }
            } else {
                TextField("Text", text: $text, prompt: Text("© Your Name"))
                Picker("Size:", selection: $size) {
                    ForEach(Watermark.sizes, id: \.size) {
                        Text($0.name).tag($0.size)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { done(mark) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(mark == nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func chooseLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if !logo.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: logo)
                .deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url { logo = url.path }
    }
}
