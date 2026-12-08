import AppKit
import Vision

// Draws Resources/Filer.icns: a Finder-style split face whose dividing
// line is the profile traced from a portrait photo (Vision person mask).
//   swift scripts/make-icon.swift photo.png icon.png
//   mkdir Filer.iconset; for s in 16 32 128 256 512; do
//     sips -z $s $s icon.png --out Filer.iconset/icon_${s}x${s}.png
//     sips -z $((s*2)) $((s*2)) icon.png \
//       --out Filer.iconset/icon_${s}x${s}@2x.png; done
//   iconutil -c icns Filer.iconset -o Resources/Filer.icns
let src = NSImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))!
    .cgImage(forProposedRect: nil, context: nil, hints: nil)!
let req = VNGeneratePersonSegmentationRequest()
req.qualityLevel = .accurate
req.outputPixelFormat = kCVPixelFormatType_OneComponent8
try VNImageRequestHandler(cgImage: src).perform([req])
let mask = req.results!.first!.pixelBuffer
CVPixelBufferLockBaseAddress(mask, .readOnly)
let mw = CVPixelBufferGetWidth(mask), mh = CVPixelBufferGetHeight(mask)
let stride_ = CVPixelBufferGetBytesPerRow(mask)
let px = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: UInt8.self)
let sx = Double(src.width) / Double(mw), sy = Double(src.height) / Double(mh)

// Leftmost person pixel per row between the hair top and the neck.
let top = 28.0, bottom = 300.0
var raw: [CGPoint] = []
for y in stride(from: Int(top / sy), to: Int(bottom / sy), by: 4) {
    if let x = (0..<mw).first(where: { px[y * stride_ + $0] > 127 }) {
        raw.append(CGPoint(x: Double(x) * sx, y: Double(y) * sy))
    }
}
// Smooth (moving average of 9).
let k = 7
let prof = raw.indices.map { i -> CGPoint in
    let w = raw[max(0, i - k)...min(raw.count - 1, i + k)]
    return CGPoint(x: w.map(\.x).reduce(0, +) / Double(w.count),
                   y: w.map(\.y).reduce(0, +) / Double(w.count))
}

let N = 1024.0
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let scale = 824.0 / (bottom - top + 20)
// Photo → icon (icon y up). Photo x 140 sits a little left of centre.
func map(_ p: CGPoint) -> CGPoint {
    CGPoint(x: 470 + (p.x - 140) * scale,
            y: N - (100 + (p.y - top + 10) * scale))
}
var line = prof.map(map)
line.insert(CGPoint(x: line[0].x, y: N), at: 0)
line.append(CGPoint(x: line.last!.x, y: 0))

let ctx = CGContext(data: nil, width: Int(N), height: Int(N),
    bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func grad(_ a: [CGFloat], _ b: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: [
        CGColor(colorSpace: rgb, components: a + [1])!,
        CGColor(colorSpace: rgb, components: b + [1])!] as CFArray,
        locations: [0, 1])!
}
let squircle = CGPath(roundedRect: body, cornerWidth: 185,
                      cornerHeight: 185, transform: nil)

func smooth(_ pts: [CGPoint]) -> CGPath {
    // Quadratic curves through midpoints: no corners, no wobble.
    let path = CGMutablePath()
    path.move(to: pts[0])
    for i in 1..<pts.count - 1 {
        let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2,
                          y: (pts[i].y + pts[i + 1].y) / 2)
        path.addQuadCurve(to: mid, control: pts[i])
    }
    path.addLine(to: pts.last!)
    return path
}
// Soft drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28,
              color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(squircle); ctx.setFillColor(gray: 1, alpha: 1); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
// Light right half.
ctx.drawLinearGradient(grad([0.97, 0.98, 1.0], [0.80, 0.86, 0.93]),
    start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
// Blue left half: everything left of the profile.
ctx.saveGState()
ctx.addPath(smooth(line))
ctx.addLine(to: CGPoint(x: 0, y: 0)); ctx.addLine(to: CGPoint(x: 0, y: N))
ctx.closePath(); ctx.clip()
ctx.drawLinearGradient(grad([0.16, 0.62, 1.0], [0.04, 0.36, 0.86]),
    start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
ctx.restoreGState()

// Profile line.
ctx.setStrokeColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1)
ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.setLineWidth(22)
ctx.addPath(smooth(line)); ctx.strokePath()

// Finder eyes at the photo's eye level, and a grin at its mouth level.
let eyeY = map(CGPoint(x: 0, y: 128)).y
for x in [300.0, 690.0] {
    ctx.addPath(CGPath(roundedRect: CGRect(x: x - 24, y: eyeY - 70,
        width: 48, height: 140), cornerWidth: 24, cornerHeight: 24,
        transform: nil))
}
ctx.setFillColor(red: 0.07, green: 0.08, blue: 0.12, alpha: 1)
ctx.fillPath()
let mouthY = map(CGPoint(x: 0, y: 192)).y
ctx.move(to: CGPoint(x: 300, y: mouthY + 30))
ctx.addQuadCurve(to: CGPoint(x: 770, y: mouthY + 40),
                 control: CGPoint(x: 540, y: mouthY - 110))
ctx.strokePath()
ctx.restoreGState()

try NSBitmapImageRep(cgImage: ctx.makeImage()!)
    .representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
