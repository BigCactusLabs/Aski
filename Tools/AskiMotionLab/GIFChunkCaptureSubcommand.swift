import Aski
import ArgumentParser
import CoreGraphics
import Darwin
import Foundation
import ImageIO

/// ASKI-4 2026-11-30 capture process: one control or chunked GIF encode of the
/// frozen 2026-11-13 workload per invocation, for separate-process peak-RSS pairs.
/// See Scripts/research/aski4-2026-11-30/protocol.json.
public struct GIFChunkCaptureSubcommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "gif-chunk-capture",
        abstract:
            "ASKI-4 research: one control or chunked-join GIF encode of the frozen long-GIF workload; writes a JSON peak-memory record."
    )

    public enum Encoder: String, CaseIterable, ExpressibleByArgument {
        case control
        case chunked
    }

    @Option(help: "control (ASCIIGIFEncoder.write over a retained frame array) | chunked.")
    public var encoder: Encoder

    @Option(help: "Frames per in-memory ImageIO chunk (chunked only; 1...4096).")
    public var chunkSize: Int?

    @Option(help: "Rendered frames to encode (1...20000).")
    public var frames: Int

    @Option(help: "New JSON record path; must not exist.")
    public var report: String

    @Option(help: "Abort when phys_footprint exceeds this many bytes.")
    public var footprintLimit: UInt64 = 4 * 1024 * 1024 * 1024

    public init() {}

    public func validate() throws {
        guard (1...20000).contains(frames) else { throw ValidationError("--frames must be in 1...20000") }
        switch encoder {
        case .control:
            guard chunkSize == nil else { throw ValidationError("--chunk-size applies only to chunked") }
        case .chunked:
            guard let chunkSize, (1...4096).contains(chunkSize) else {
                throw ValidationError("chunked needs --chunk-size in 1...4096")
            }
        }
        guard !FileManager.default.fileExists(atPath: report) else {
            throw ValidationError("--report \(report) already exists")
        }
    }

    public func run() throws {
        let record = try GIFChunkCapture.run(
            encoder: encoder, chunkSize: chunkSize, frames: frames, footprintLimit: footprintLimit
        )
        let json = JSONEncoder()
        json.outputFormatting = [.prettyPrinted, .sortedKeys]
        try json.encode(record).write(to: URL(fileURLWithPath: report), options: .withoutOverwriting)
        if let failure = record.failure { throw ValidationError(failure) }
    }
}

struct GIFChunkCaptureRecord: Encodable {
    let schemaVersion = 1
    let encoder: String
    let chunkSize: Int?
    let frames: Int
    let renderedWidth: Int
    let renderedHeight: Int
    let renderedBytesPerRow: Int
    let renderedFrameBytes: Int
    /// getrusage(RUSAGE_SELF).ru_maxrss at process end; bytes on Darwin.
    let maxRSSBytes: Int
    /// Largest phys_footprint sampled after every frame and after the encode.
    let sampledPeakFootprintBytes: UInt64
    let encodeWallSeconds: Double
    let fileBytes: Int?
    let decodedFrameCount: Int?
    let decodedLoopCount: Int?
    let decodedCanvas: [Int]?
    let decodedDelaysAllMatch: Bool?
    let failure: String?
}

enum GIFChunkCapture {
    static func run(
        encoder: GIFChunkCaptureSubcommand.Encoder, chunkSize: Int?, frames count: Int, footprintLimit: UInt64
    ) throws -> GIFChunkCaptureRecord {
        // Frozen 2026-11-13 workload: Benchmarks makeGradient 640x360, 80 columns,
        // system 10 pt, opaque black, scale 1, a fresh render per frame, 0.04 s, loop 0.
        let grid = DefaultConverter().convert(makeGradient(width: 640, height: 360), columns: 80)
        let font = ASCIIFont.system(size: 10)
        let background = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let probe = grid.renderImage(font: font, backgroundColor: background, scale: 1)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aski4-gif-chunk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("out.gif")

        var peak = footprintBytes()
        var failure: String?
        func sample() throws {
            let now = footprintBytes()
            peak = max(peak, now)
            if now > footprintLimit {
                throw ValidationError("phys_footprint \(now) exceeded the \(footprintLimit)-byte abort limit")
            }
        }
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            switch encoder {
            case .control:
                var rendered: [RenderedGIFFrame] = []
                for _ in 0..<count {
                    rendered.append(
                        RenderedGIFFrame(
                            image: grid.renderImage(font: font, backgroundColor: background, scale: 1), delay: 0.04))
                    try sample()
                }
                try ASCIIGIFEncoder().write(rendered, loopCount: 0, to: output)
                try sample()
            case .chunked:
                let writer = try ChunkedGIFWriter(chunkSize: chunkSize ?? 1, loopCount: 0, to: output)
                for _ in 0..<count {
                    try autoreleasepool {
                        try writer.append(
                            RenderedGIFFrame(
                                image: grid.renderImage(font: font, backgroundColor: background, scale: 1), delay: 0.04))
                    }
                    try sample()
                }
                try writer.finish()
                try sample()
            }
        } catch {
            failure = String(describing: error)
        }
        let wall = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)

        var fileBytes: Int?
        var decodedCount: Int?
        var decodedLoop: Int?
        var decodedCanvas: [Int]?
        var delaysMatch: Bool?
        if failure == nil {
            fileBytes = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? nil
            if let info = try? ASCIIGIFDecoder().containerInfo(ofGIFAt: output) {
                decodedCount = info.frameCount
                decodedLoop = info.loopCount
                decodedCanvas = [Int(info.canvasSize.width), Int(info.canvasSize.height)]
                delaysMatch = info.frameDelays.allSatisfy { abs($0 - 0.04) < 0.0005 }
                if info.frameCount != count || info.loopCount != 0 || delaysMatch != true
                    || decodedCanvas != [probe.width, probe.height]
                {
                    failure = "decoded metadata differs from the requested workload"
                }
            } else {
                failure = "output does not decode"
            }
        }
        return GIFChunkCaptureRecord(
            encoder: encoder.rawValue, chunkSize: chunkSize, frames: count,
            renderedWidth: probe.width, renderedHeight: probe.height,
            renderedBytesPerRow: probe.bytesPerRow, renderedFrameBytes: probe.bytesPerRow * probe.height,
            maxRSSBytes: Int(usage.ru_maxrss), sampledPeakFootprintBytes: peak, encodeWallSeconds: wall,
            fileBytes: fileBytes, decodedFrameCount: decodedCount, decodedLoopCount: decodedLoop,
            decodedCanvas: decodedCanvas, decodedDelaysAllMatch: delaysMatch, failure: failure
        )
    }

    static func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    /// Exact body of `makeGradient` in Benchmarks/AskiBenchmarks/Benchmarks.swift.
    static func makeGradient(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )!

        for x in 0..<width {
            let t = CGFloat(x) / CGFloat(width - 1)
            context.setFillColor(red: t, green: t, blue: t, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }

        return context.makeImage()!
    }
}
