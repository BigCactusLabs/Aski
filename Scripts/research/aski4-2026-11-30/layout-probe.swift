// ASKI-4 layout probe (2026-11-30). Writes GIFs with ImageIO using exactly the
// properties ASCIIGIFEncoder sets (file loop count, per-frame delay, destination
// count = frames) and dumps their GIF89a block structure.
// Usage: xcrun swift layout-probe.swift <new-output-dir>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func image(_ w: Int, _ h: Int, _ px: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> CGImage {
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let (r, g, b, a) = px(x, y); let o = (y * w + x) * 4
        // premultiplied
        buf[o] = UInt8(Int(r) * Int(a) / 255); buf[o + 1] = UInt8(Int(g) * Int(a) / 255)
        buf[o + 2] = UInt8(Int(b) * Int(a) / 255); buf[o + 3] = a
    } }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: CGDataProvider(data: Data(buf) as CFData)!, decode: nil, shouldInterpolate: false,
        intent: .defaultIntent)!
}

func encode(_ frames: [CGImage], delays: [Double], loop: Int) -> Data {
    let data = NSMutableData()
    let d = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil)!
    CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loop]] as CFDictionary)
    for (f, delay) in zip(frames, delays) {
        CGImageDestinationAddImage(d, f, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    precondition(CGImageDestinationFinalize(d))
    return data as Data
}

func encodeURL(_ frames: [CGImage], delays: [Double], loop: Int, url: URL) -> Data {
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
    CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loop]] as CFDictionary)
    for (f, delay) in zip(frames, delays) {
        CGImageDestinationAddImage(d, f, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    precondition(CGImageDestinationFinalize(d))
    return try! Data(contentsOf: url)
}

func hex(_ b: some Collection<UInt8>) -> String { b.map { String(format: "%02x", $0) }.joined() }

func dump(_ data: Data) -> [String] {
    let b = [UInt8](data); var p = 0; var out: [String] = []
    func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    out.append("header \(String(bytes: b[0..<6], encoding: .ascii)!) bytes=\(b.count)")
    let packed = b[10]
    let gct = packed & 0x80 != 0; let gctSize = gct ? 3 * (1 << (Int(packed & 7) + 1)) : 0
    out.append("LSD w=\(u16(6)) h=\(u16(8)) packed=0x\(String(format: "%02x", packed)) gct=\(gct) colorRes=\((packed >> 4) & 7) sort=\((packed >> 3) & 1) gctEntries=\(gctSize / 3) bgIndex=\(b[11]) aspect=\(b[12])")
    p = 13 + gctSize
    var frame = 0
    while p < b.count {
        let intro = b[p]
        if intro == 0x21 {
            let label = b[p + 1]; var q = p + 2; var payload: [UInt8] = []; var subs = 0
            while b[q] != 0 { payload += b[(q + 1)...(q + Int(b[q]))]; q += Int(b[q]) + 1; subs += 1 }
            q += 1
            switch label {
            case 0xF9:
                let pk = payload[0]
                out.append("@\(p) GCE disposal=\((pk >> 2) & 7) userInput=\((pk >> 1) & 1) transparentFlag=\(pk & 1) delayCs=\(Int(payload[1]) | Int(payload[2]) << 8) transparentIndex=\(payload[3]) raw=\(hex(b[p..<q]))")
            case 0xFF:
                out.append("@\(p) APP id=\(String(bytes: payload.prefix(11), encoding: .ascii) ?? "?") subBlocks=\(subs) dataBytes=\(payload.count) raw=\(hex(b[p..<min(q, p + 40)]))")
            case 0xFE:
                out.append("@\(p) COMMENT bytes=\(payload.count) text=\(String(bytes: payload, encoding: .ascii) ?? "?")")
            default:
                out.append("@\(p) EXT label=0x\(String(format: "%02x", label)) bytes=\(payload.count)")
            }
            p = q
        } else if intro == 0x2C {
            let pk = b[p + 9]; let lct = pk & 0x80 != 0; let lctSize = lct ? 3 * (1 << (Int(pk & 7) + 1)) : 0
            var q = p + 10 + lctSize; let minCode = b[q]; q += 1; var lzw = 0; var subs = 0
            while b[q] != 0 { lzw += Int(b[q]); q += Int(b[q]) + 1; subs += 1 }
            q += 1
            out.append("@\(p) IMAGE[\(frame)] left=\(u16(p + 1)) top=\(u16(p + 3)) w=\(u16(p + 5)) h=\(u16(p + 7)) packed=0x\(String(format: "%02x", pk)) lct=\(lct) interlace=\((pk >> 6) & 1) sort=\((pk >> 5) & 1) lctEntries=\(lctSize / 3) lzwMinCode=\(minCode) subBlocks=\(subs) lzwBytes=\(lzw)")
            frame += 1; p = q
        } else if intro == 0x3B {
            out.append("@\(p) TRAILER"); p += 1
            if p != b.count { out.append("TRAILING-BYTES \(b.count - p)") }
        } else { out.append("@\(p) UNKNOWN 0x\(String(format: "%02x", intro))"); break }
    }
    return out
}

let w = 48, h = 24
// Fixture sets. Each frame differs in content; "static" repeats frame 0.
let sets: [(String, [CGImage])] = [
    ("opaque-distinct", (0..<3).map { i in image(w, h) { x, y in
        ((x + y) % 7 == i ? (230, 226, 210, 255) : (UInt8(10 + 60 * i), 0, 0, 255)) } }),
    ("opaque-static", (0..<3).map { _ in image(w, h) { x, y in ((x * 5) % 255 == 0 ? (255, 255, 255, 255) : (UInt8(x * 5), UInt8(y * 10), 40, 255)) } }),
    ("opaque-subregion", (0..<3).map { i in image(w, h) { x, y in
        (x >= 10 && x < 20 && y >= 5 && y < 12) ? (UInt8(80 * i), 200, 50, 255) : (20, 20, 20, 255) } }),
    ("alpha-mixed", (0..<3).map { i in image(w, h) { x, y in
        ((x / 4 + i) % 2 == 0) ? (UInt8(70 * (i + 1)), 120, 220, 255) : (0, 0, 0, 0) } }),
    ("alpha-halftone", (0..<3).map { i in image(w, h) { x, y in
        (y < 8) ? (0, 0, 0, 0) : (y < 16 ? (255, 100, 0, 128) : (UInt8(i * 100), 255, 255, 255)) } }),
    ("many-colors", (0..<3).map { i in image(w, h) { x, y in (UInt8((x * 5 + i * 40) % 256), UInt8((y * 10 + i * 20) % 256), UInt8((x * y + i) % 256), 255) } }),
]
let delays = [0.04, 0.1, 0.5]
let island: (Int, Int, Int) -> (UInt8, UInt8, UInt8, UInt8) = { i, x, y in
    (x >= 4 + 8 * i && x < 10 + 8 * i && y >= 6 && y < 12) ? (250, 40, 40, 255) : (0, 0, 0, 0) }
let transitions: [(String, [CGImage])] = [
    ("opaque-then-alpha", [image(w, h) { _, _ in (200, 200, 30, 255) },
                           image(w, h) { x, _ in x < 24 ? (0, 0, 0, 0) : (30, 30, 200, 255) },
                           image(w, h) { _, _ in (200, 200, 30, 255) }]),
    ("alpha-then-opaque", [image(w, h) { x, _ in x < 24 ? (0, 0, 0, 0) : (30, 30, 200, 255) },
                           image(w, h) { _, _ in (200, 200, 30, 255) },
                           image(w, h) { x, _ in x >= 24 ? (0, 0, 0, 0) : (30, 30, 200, 255) }]),
    ("alpha-island", (0..<3).map { i in image(w, h) { x, y in island(i, x, y) } }),
    ("opaque-then-island", [image(w, h) { _, _ in (200, 200, 30, 255) },
                            image(w, h) { _, _ in (100, 200, 30, 255) },
                            image(w, h) { x, y in island(2, x, y) }]),
]
let allSets = sets + transitions
func decodeAlpha(_ data: Data) -> [[UInt8]] {
    let src = CGImageSourceCreateWithData(data as CFData, nil)!
    return (0..<CGImageSourceGetCount(src)).map { i in
        let img = CGImageSourceCreateImageAtIndex(src, i, nil)!
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 3, to: buf.count, by: 4).map { buf[$0] }
    }
}
func sourceAlpha(_ img: CGImage) -> [UInt8] {
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return stride(from: 3, to: buf.count, by: 4).map { buf[$0] }
}
var report: [String] = []
var urlSame = true
for (name, frames) in allSets {
    let whole = encode(frames, delays: delays, loop: 0)
    try whole.write(to: outDir.appendingPathComponent("\(name)-whole3.gif"))
    let viaURL = encodeURL(frames, delays: delays, loop: 0, url: outDir.appendingPathComponent("\(name)-url3.gif"))
    let same = viaURL == whole; urlSame = urlSame && same
    report.append("=== \(name): 3 frames, one destination (in-memory) — byteIdenticalToURLDestination=\(same)")
    report += dump(whole)
    let dec = decodeAlpha(whole)
    for (i, f) in frames.enumerated() {
        let s = sourceAlpha(f)
        let binarySrc = s.map { $0 >= 128 ? UInt8(255) : 0 }
        let mism = zip(binarySrc, dec[i]).filter { $0 != $1 }.count
        report.append("decoded frame \(i): alphaValues=\(Set(dec[i]).sorted()) pixelsWhereDecodedAlphaDiffersFromThresholdedSource=\(mism)")
    }
    let c1 = encode(Array(frames[0..<2]), delays: Array(delays[0..<2]), loop: 0)
    let c2 = encode([frames[2]], delays: [delays[2]], loop: 0)
    try c1.write(to: outDir.appendingPathComponent("\(name)-chunkA2.gif"))
    try c2.write(to: outDir.appendingPathComponent("\(name)-chunkB1.gif"))
    report.append("=== \(name): chunk A = frames 0-1")
    report += dump(c1)
    report.append("=== \(name): chunk B = frame 2")
    report += dump(c2)
}
// Loop variants: does loop=1 omit NETSCAPE? (encoder allows 0...32767)
for loop in [0, 1, 2, 32767] {
    let d = encode([sets[0].1[0]], delays: [0.1], loop: loop)
    report.append("=== loop=\(loop), 1 frame")
    report += dump(d)
}
report.append("allInMemoryEqualURL=\(urlSame)")
let text = report.joined(separator: "\n") + "\n"
try text.write(to: outDir.appendingPathComponent("layout.txt"), atomically: true, encoding: .utf8)
print(text)
