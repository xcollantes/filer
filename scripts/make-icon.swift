import AppKit

// Turns square artwork into Resources/Filer.icns: rounds the corners
// (dropping whatever background sits outside them) and fits it in the
// standard 824 px of a 1024 px macOS icon, with a soft shadow.
//   swift scripts/make-icon.swift art.png icon.png
//   mkdir Filer.iconset; for s in 16 32 128 256 512; do
//     sips -z $s $s icon.png --out Filer.iconset/icon_${s}x${s}.png
//     sips -z $((s*2)) $((s*2)) icon.png \
//       --out Filer.iconset/icon_${s}x${s}@2x.png; done
//   iconutil -c icns Filer.iconset -o Resources/Filer.icns
let art = NSImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))!
    .cgImage(forProposedRect: nil, context: nil, hints: nil)!
let n = 1024, box = CGRect(x: 100, y: 100, width: 824, height: 824)
// The artwork's own corner is about a quarter of its width; a slightly
// larger radius trims its dark edge.
let shape = CGPath(roundedRect: box.insetBy(dx: 2, dy: 2),
                   cornerWidth: 212, cornerHeight: 212, transform: nil)
let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24,
              color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(shape)
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0)
ctx.addPath(shape)
ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(art, in: box)
let out = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! out.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
