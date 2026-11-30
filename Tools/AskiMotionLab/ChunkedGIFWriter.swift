import Aski
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ASKI-4 research arm, 2026-11-30: chunked in-memory ImageIO GIF destinations
/// joined at byte level into one GIF file. Lab-only; production GIF output still
/// uses `ASCIIGIFEncoder.write`, and nothing here is wired into it.
///
/// Every `chunkSize` frames are encoded by ImageIO into a `CGImageDestinationCreateWithData`
/// destination with the same properties the production encoder sets, finalized
/// and released. The writer then streams the chunk's blocks to a `FileHandle`:
///
/// - Chunk 1 is copied verbatim (header, logical screen descriptor, global table,
///   NETSCAPE block, frames). With one chunk the file equals ImageIO's own output.
/// - Later chunks contribute only their frames. A frame that used its chunk's
///   global table gets that table as a local colour table; the Graphic Control
///   Extension and LZW data are copied unchanged, so delay, disposal and the
///   transparent index (which refers to the copied table) keep their values.
///   Later chunks' NETSCAPE and comment blocks are dropped.
///
/// One boundary rule, from the 2026-11-30 layout probe: ImageIO writes disposal 1
/// with diff sub-rectangles for an all-opaque multi-frame file, disposal 2 when a
/// frame has transparency, and a full-canvas first frame. If the previous chunk
/// ended on a frame whose disposal is not 2 and the next chunk's first decoded
/// frame has a transparent pixel, the earlier pixels would show through. The
/// writer then re-encodes that previous last frame alone (ImageIO writes a single
/// frame full-canvas with disposal 2) and writes that version instead. This is
/// why the last image of each chunk stays alive until the next chunk is encoded.
///
/// Only the joined file sits in the owned sibling staging directory. Any failure
/// closes the handle, removes the staging directory and leaves the destination
/// untouched; later calls throw.
final class ChunkedGIFWriter {
    /// Encodes one chunk in memory; nil means ImageIO could not finalize it.
    typealias ChunkEncoder = (_ frames: [RenderedGIFFrame], _ loopCount: Int) -> Data?

    enum JoinError: Error, Equatable, CustomStringConvertible {
        case invalidChunkSize(Int)
        case chunkEncodeFailed(chunk: Int)
        case malformedChunk(chunk: Int, reason: String)
        case canvasMismatch(chunk: Int)
        case firstFrameNotFullCanvas(chunk: Int)
        case unexpectedBoundaryFrame(chunk: Int)
        case decodedFrameCountMismatch(expected: Int, decoded: Int)
        case writerClosed

        var description: String {
            switch self {
            case .invalidChunkSize(let size): "chunk size \(size) must be at least 1"
            case .chunkEncodeFailed(let chunk): "ImageIO could not finalize chunk \(chunk)"
            case .malformedChunk(let chunk, let reason): "chunk \(chunk) is not a joinable GIF: \(reason)"
            case .canvasMismatch(let chunk): "chunk \(chunk) canvas differs from chunk 1"
            case .firstFrameNotFullCanvas(let chunk): "chunk \(chunk) first frame does not cover the canvas"
            case .unexpectedBoundaryFrame(let chunk):
                "re-encoded last frame of chunk \(chunk) is not a full-canvas disposal-2 frame"
            case .decodedFrameCountMismatch(let expected, let decoded):
                "joined GIF decodes to \(decoded) frames, expected \(expected)"
            case .writerClosed: "writer already finished or failed"
            }
        }
    }

    let chunkSize: Int
    let loopCount: Int
    let destination: URL
    let stagingDirectory: URL
    private let stagedFile: URL
    private let encodeChunk: ChunkEncoder
    private var handle: FileHandle?
    private var buffered: [RenderedGIFFrame] = []
    private var chunkIndex = 0
    private var framesAppended = 0
    private var subFloorDelayCount = 0
    private var minDelay = Double.greatestFiniteMagnitude
    private var canvas: (width: Int, height: Int)?
    private var firstApplicationExtensions: [Data] = []
    /// Previous chunk's last frame: bytes not yet written, its disposal, and the
    /// image kept for a possible single-frame re-encode at the next boundary.
    private var pending: (bytes: Data, trailing: Data, disposal: UInt8, frame: RenderedGIFFrame)?

    init(chunkSize: Int, loopCount: Int, to url: URL, encodeChunk: @escaping ChunkEncoder = ChunkedGIFWriter.imageIOChunk)
        throws
    {
        guard chunkSize >= 1 else { throw JoinError.invalidChunkSize(chunkSize) }
        guard (0...32767).contains(loopCount) else { throw GIFEncodeError.invalidLoopCount(loopCount) }
        self.chunkSize = chunkSize
        self.loopCount = loopCount
        self.destination = url
        self.encodeChunk = encodeChunk
        stagingDirectory = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).aski-gif-staging-\(UUID().uuidString)", isDirectory: true)
        stagedFile = stagingDirectory.appendingPathComponent("joined.gif")
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        guard FileManager.default.createFile(atPath: stagedFile.path, contents: nil) else {
            try? FileManager.default.removeItem(at: stagingDirectory)
            throw GIFEncodeError.cannotCreateDestination(stagedFile.path)
        }
        do {
            handle = try FileHandle(forWritingTo: stagedFile)
        } catch {
            try? FileManager.default.removeItem(at: stagingDirectory)
            throw error
        }
    }

    deinit { abort() }

    func append(_ frame: RenderedGIFFrame) throws {
        guard handle != nil else { throw JoinError.writerClosed }
        let delay = Self.normalizedDelay(frame.delay)
        if delay < 0.02 { subFloorDelayCount += 1 }
        minDelay = min(minDelay, delay)
        buffered.append(RenderedGIFFrame(image: frame.image, delay: delay))
        framesAppended += 1
        if buffered.count == chunkSize { try guarded { try flushChunk() } }
    }

    @discardableResult
    func finish() throws -> GIFEncodeReport {
        guard handle != nil else { throw JoinError.writerClosed }
        return try guarded {
            guard framesAppended > 0 else { throw GIFEncodeError.noFrames }
            if !buffered.isEmpty { try flushChunk() }
            if let pending {
                try write(pending.bytes)
                try write(pending.trailing)
            }
            pending = nil
            try write(Data([0x3B]))
            try handle?.close()
            handle = nil
            let header = try ASCIIGIFDecoder().containerHeader(ofGIFAt: stagedFile)
            guard header.frameCount == framesAppended else {
                throw JoinError.decodedFrameCountMismatch(expected: framesAppended, decoded: header.frameCount)
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: stagedFile)
            } else {
                try FileManager.default.moveItem(at: stagedFile, to: destination)
            }
            try? FileManager.default.removeItem(at: stagingDirectory)
            return GIFEncodeReport(
                framesWritten: framesAppended,
                loopCount: header.loopCount,
                subFloorDelayCount: subFloorDelayCount,
                minDelay: minDelay
            )
        }
    }

    /// Closes the handle and removes the staging directory. Idempotent.
    func abort() {
        try? handle?.close()
        handle = nil
        buffered.removeAll()
        pending = nil
        try? FileManager.default.removeItem(at: stagingDirectory)
    }

    private func guarded<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            abort()
            throw error
        }
    }

    private func write(_ data: Data) throws {
        guard let handle else { throw JoinError.writerClosed }
        try handle.write(contentsOf: data)
    }

    private func flushChunk() throws {
        chunkIndex += 1
        let chunk = chunkIndex
        let frames = buffered
        buffered.removeAll(keepingCapacity: true)
        let data = try autoreleasepool { () throws -> Data in
            guard let data = encodeChunk(frames, loopCount) else { throw JoinError.chunkEncodeFailed(chunk: chunk) }
            return data
        }
        let layout = try GIFChunkLayout(data, chunk: chunk)
        guard layout.frames.count == frames.count else {
            throw JoinError.malformedChunk(chunk: chunk, reason: "\(layout.frames.count) frames for \(frames.count) images")
        }
        let last = layout.frames[layout.frames.count - 1]
        if chunk == 1 {
            canvas = (layout.width, layout.height)
            firstApplicationExtensions = layout.applicationExtensions
            try write(data.subdata(in: 0..<last.start))
            pending = (
                data.subdata(in: last.start..<last.end), data.subdata(in: last.end..<layout.trailerOffset),
                last.disposal, frames[frames.count - 1]
            )
            return
        }
        guard let canvas, layout.width == canvas.width, layout.height == canvas.height else {
            throw JoinError.canvasMismatch(chunk: chunk)
        }
        guard layout.applicationExtensions.allSatisfy(firstApplicationExtensions.contains) else {
            throw JoinError.malformedChunk(chunk: chunk, reason: "application extension differs from chunk 1")
        }
        guard layout.frames[0].coversCanvas(layout) else { throw JoinError.firstFrameNotFullCanvas(chunk: chunk) }
        if var previous = pending {
            if previous.disposal != 2, try Self.firstFrameHasTransparency(data, chunk: chunk) {
                previous.bytes = try reencodedFullCanvas(previous.frame, previousChunk: chunk - 1)
                previous.disposal = 2
            }
            try write(previous.bytes)
            try write(previous.trailing)
            pending = nil
        }
        for frame in layout.frames.dropLast() {
            try write(layout.localTableBytes(for: frame, in: data))
        }
        pending = (layout.localTableBytes(for: last, in: data), Data(), last.disposal, frames[frames.count - 1])
    }

    private func reencodedFullCanvas(_ frame: RenderedGIFFrame, previousChunk: Int) throws -> Data {
        try autoreleasepool {
            guard let data = encodeChunk([frame], loopCount) else {
                throw JoinError.chunkEncodeFailed(chunk: previousChunk)
            }
            let layout = try GIFChunkLayout(data, chunk: previousChunk)
            guard layout.frames.count == 1, let only = layout.frames.first, only.disposal == 2,
                only.coversCanvas(layout), layout.width == canvas?.width, layout.height == canvas?.height
            else { throw JoinError.unexpectedBoundaryFrame(chunk: previousChunk) }
            return layout.localTableBytes(for: only, in: data)
        }
    }

    /// Decodes the chunk's first composed frame and reports any alpha below 255.
    static func firstFrameHasTransparency(_ data: Data, chunk: Int) throws -> Bool {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw JoinError.malformedChunk(chunk: chunk, reason: "first frame does not decode") }
            let width = image.width
            let height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { throw JoinError.malformedChunk(chunk: chunk, reason: "first frame cannot be drawn") }
            return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 255 }
        }
    }

    /// The same ImageIO calls and properties as `ASCIIGIFEncoder.write`, written to memory.
    static func imageIOChunk(_ frames: [RenderedGIFFrame], loopCount: Int) -> Data? {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, UTType.gif.identifier as CFString, frames.count, nil
            )
        else { return nil }
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for frame in frames {
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frame.delay]
            ]
            CGImageDestinationAddImage(destination, frame.image, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Copy of `ASCIIGIFEncoder.normalizedDelay` (internal to the library).
    static func normalizedDelay(_ delay: TimeInterval) -> TimeInterval {
        guard delay.isFinite, delay > 0 else { return 0.1 }
        return delay
    }
}

/// Block offsets of one ImageIO-written GIF chunk.
struct GIFChunkLayout {
    struct Frame {
        /// Start of the frame's Graphic Control Extension, or of its image
        /// descriptor when it has none.
        let start: Int
        let descriptor: Int
        let end: Int
        let disposal: UInt8
        let left: Int
        let top: Int
        let width: Int
        let height: Int
        let hasLocalTable: Bool

        func coversCanvas(_ layout: GIFChunkLayout) -> Bool {
            left == 0 && top == 0 && width == layout.width && height == layout.height
        }
    }

    let width: Int
    let height: Int
    let screenPacked: UInt8
    let globalTable: Range<Int>?
    let frames: [Frame]
    let applicationExtensions: [Data]
    let trailerOffset: Int

    init(_ data: Data, chunk: Int) throws {
        let bytes = [UInt8](data)
        func fail(_ reason: String) -> ChunkedGIFWriter.JoinError { .malformedChunk(chunk: chunk, reason: reason) }
        func need(_ end: Int) throws { if end > bytes.count { throw fail("truncated at byte \(bytes.count)") } }
        func u16(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
        /// Returns the offset after a data sub-block chain and its terminator.
        func skipSubBlocks(_ offset: Int) throws -> Int {
            var cursor = offset
            while true {
                try need(cursor + 1)
                let length = Int(bytes[cursor])
                cursor += 1
                if length == 0 { return cursor }
                try need(cursor + length)
                cursor += length
            }
        }

        try need(13)
        let signature = String(decoding: bytes[0..<6], as: UTF8.self)
        guard signature == "GIF87a" || signature == "GIF89a" else { throw fail("signature \(signature)") }
        width = u16(6)
        height = u16(8)
        screenPacked = bytes[10]
        var cursor = 13
        if screenPacked & 0x80 != 0 {
            let size = 3 * (1 << (Int(screenPacked & 0x07) + 1))
            try need(cursor + size)
            globalTable = cursor..<(cursor + size)
            cursor += size
        } else {
            globalTable = nil
        }

        var frames: [Frame] = []
        var applications: [Data] = []
        var control: (start: Int, disposal: UInt8)?
        var trailer: Int?
        while trailer == nil {
            try need(cursor + 1)
            switch bytes[cursor] {
            case 0x21:
                try need(cursor + 2)
                let label = bytes[cursor + 1]
                let end = try skipSubBlocks(cursor + 2)
                switch label {
                case 0xF9:
                    guard control == nil, bytes[cursor + 2] == 4 else { throw fail("unexpected graphic control block") }
                    control = (cursor, (bytes[cursor + 3] >> 2) & 0x07)
                case 0xFF:
                    applications.append(data.subdata(in: cursor..<end))
                case 0xFE:
                    break
                default:
                    throw fail("extension label 0x\(String(label, radix: 16))")
                }
                cursor = end
            case 0x2C:
                try need(cursor + 10)
                let packed = bytes[cursor + 9]
                let hasLocal = packed & 0x80 != 0
                var dataStart = cursor + 10
                if hasLocal { dataStart += 3 * (1 << (Int(packed & 0x07) + 1)) }
                if !hasLocal && globalTable == nil { throw fail("frame without a colour table") }
                try need(dataStart + 1)
                let end = try skipSubBlocks(dataStart + 1)
                frames.append(
                    Frame(
                        start: control?.start ?? cursor, descriptor: cursor, end: end,
                        disposal: control?.disposal ?? 0, left: u16(cursor + 1), top: u16(cursor + 3),
                        width: u16(cursor + 5), height: u16(cursor + 7), hasLocalTable: hasLocal
                    ))
                control = nil
                cursor = end
            case 0x3B:
                trailer = cursor
            default:
                throw fail("block introducer 0x\(String(bytes[cursor], radix: 16)) at byte \(cursor)")
            }
        }
        guard let trailer, trailer == bytes.count - 1 else { throw fail("bytes after the trailer") }
        guard control == nil else { throw fail("graphic control block without a frame") }
        guard !frames.isEmpty else { throw fail("no frames") }
        self.frames = frames
        applicationExtensions = applications
        trailerOffset = trailer
    }

    /// The frame's blocks with the chunk's global table moved into a local table.
    func localTableBytes(for frame: Frame, in data: Data) -> Data {
        guard !frame.hasLocalTable, let globalTable else { return data.subdata(in: frame.start..<frame.end) }
        var out = data.subdata(in: frame.start..<(frame.descriptor + 9))
        let descriptorPacked = data[data.startIndex + frame.descriptor + 9]
        let sort: UInt8 = screenPacked & 0x08 != 0 ? 0x20 : 0
        out.append(0x80 | (descriptorPacked & 0x40) | sort | (screenPacked & 0x07))
        out.append(data.subdata(in: globalTable))
        out.append(data.subdata(in: (frame.descriptor + 10)..<frame.end))
        return out
    }
}
