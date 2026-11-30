import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Aski
@testable import AskiMotionLab

/// ASKI-4 2026-11-30 research arm: chunked in-memory ImageIO destinations joined
/// at byte level (Tools/AskiMotionLab/ChunkedGIFWriter.swift), checked against
/// the production ASCIIGIFEncoder. Rules: Scripts/research/aski4-2026-11-30/protocol.json.
@Suite struct AskiChunkedGIFWriterTests {
    // MARK: Fixtures

    private static let width = 48
    private static let height = 24

    private static func image(
        width: Int = width, height: Int = height, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> CGImage {
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let offset = (y * width + x) * 4
                buffer[offset] = UInt8(Int(r) * Int(a) / 255)
                buffer[offset + 1] = UInt8(Int(g) * Int(a) / 255)
                buffer[offset + 2] = UInt8(Int(b) * Int(a) / 255)
                buffer[offset + 3] = a
            }
        }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: Data(buffer) as CFData)!, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    enum Fixture: String, CaseIterable, CustomTestStringConvertible {
        case opaqueMoving, manyColors, alphaStripes, alphaIsland, opaqueThenAlpha, renderedOpaque, renderedClear
        var testDescription: String { rawValue }
    }

    private static let delays: [Double] = [0.04, 0.1, 0.5, 0.013, 0.07, 1.0 / 12.0, 0.2]

    private static func frames(_ fixture: Fixture, count: Int) -> [RenderedGIFFrame] {
        (0..<count).map { index in
            RenderedGIFFrame(image: frameImage(fixture, index: index), delay: delays[index % delays.count])
        }
    }

    private static func frameImage(_ fixture: Fixture, index i: Int) -> CGImage {
        switch fixture {
        case .opaqueMoving:
            return image { x, y in
                (x >= (i * 3) % 40 && x < (i * 3) % 40 + 6 && y >= 4 && y < 14)
                    ? (230, 226, 210, 255) : (94, 27, 24, 255)
            }
        case .manyColors:
            return image { x, y in
                (UInt8((x * 5 + i * 37) % 256), UInt8((y * 10 + i * 23) % 256), UInt8((x * y + i * 11) % 256), 255)
            }
        case .alphaStripes:
            return image { x, _ in ((x / 4 + i) % 2 == 0) ? (UInt8(40 * (i % 6) + 20), 120, 220, 255) : (0, 0, 0, 0) }
        case .alphaIsland:
            return image { x, y in
                let left = (i * 5) % 40
                return (x >= left && x < left + 6 && y >= 6 && y < 12) ? (250, 40, 40, 255) : (0, 0, 0, 0)
            }
        case .opaqueThenAlpha:
            // Opaque runs followed by frames with transparency: exercises the
            // chunk-boundary disposal rule for most chunk sizes.
            if (i / 3) % 2 == 0 { return image { _, y in (200, UInt8(10 * y), UInt8(20 * (i % 5)), 255) } }
            return image { x, _ in x < 24 ? (0, 0, 0, 0) : (30, 30, UInt8(100 + 20 * (i % 5)), 255) }
        case .renderedOpaque, .renderedClear:
            let source = image(width: 96, height: 48) { x, y in
                let v = UInt8((x * 255 / 95 + i * 29) % 256)
                return (v, UInt8((y * 5 + i * 13) % 256), 255 - v, 255)
            }
            let grid = DefaultConverter().convert(source, columns: 24)
            let background =
                fixture == .renderedOpaque
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 1) : CGColor(red: 0, green: 0, blue: 0, alpha: 0)
            return grid.renderImage(font: .system(size: 10), backgroundColor: background, scale: 1)
        }
    }

    private func tempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AskiChunkedGIFWriterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func control(_ frames: [RenderedGIFFrame], loopCount: Int, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("control.gif")
        try ASCIIGIFEncoder().write(frames, loopCount: loopCount, to: url)
        return url
    }

    private func chunked(
        _ frames: [RenderedGIFFrame], chunkSize: Int, loopCount: Int, in directory: URL
    ) throws -> (URL, GIFEncodeReport) {
        let url = directory.appendingPathComponent("chunked-\(chunkSize).gif")
        let writer = try ChunkedGIFWriter(chunkSize: chunkSize, loopCount: loopCount, to: url)
        for frame in frames { try writer.append(frame) }
        return (url, try writer.finish())
    }

    // MARK: Decoding helpers

    /// Composed frames as premultiplied sRGB RGBA8.
    private func decodedFrames(_ url: URL) throws -> [[UInt8]] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            try rgba(#require(CGImageSourceCreateImageAtIndex(source, index, nil)))
        }
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    private func unclampedDelays(_ url: URL) throws -> [Double] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let gif = try #require(props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            return try #require(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
    }

    /// Mean absolute 8-bit channel error over pixels opaque in both images.
    private func meanAbsoluteError(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        var samples = 0
        for pixel in stride(from: 0, to: a.count, by: 4) where a[pixel + 3] == 255 && b[pixel + 3] == 255 {
            for channel in 0..<3 { total += abs(Int(a[pixel + channel]) - Int(b[pixel + channel])) }
            samples += 3
        }
        return samples == 0 ? 0 : Double(total) / Double(samples)
    }

    // MARK: AC#2 (i): byte identity when frame count <= K

    @Test(arguments: Fixture.allCases, [1, 4, 8, 16])
    func singleChunkIsByteIdenticalToCurrentEncoder(fixture: Fixture, chunkSize: Int) throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for count in Set([1, min(3, chunkSize), chunkSize]).sorted() {
            for loopCount in [0, 1, 5] {
                let frames = Self.frames(fixture, count: count)
                let expected = try Data(contentsOf: control(frames, loopCount: loopCount, in: directory))
                let (url, report) = try chunked(frames, chunkSize: chunkSize, loopCount: loopCount, in: directory)
                #expect(try Data(contentsOf: url) == expected, "count \(count) loop \(loopCount)")
                #expect(report.framesWritten == count)
                #expect(report.loopCount == loopCount)
            }
        }
    }

    // MARK: AC#2 (ii): structure and colour tolerance when frame count > K

    @Test(arguments: Fixture.allCases, [1, 4, 8, 16])
    func multiChunkMatchesCurrentEncoderStructure(fixture: Fixture, chunkSize: Int) throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let count = 2 * chunkSize + 3
        let frames = Self.frames(fixture, count: count)
        for loopCount in [0, 1, 3] {
            let controlURL = try control(frames, loopCount: loopCount, in: directory)
            let (url, report) = try chunked(frames, chunkSize: chunkSize, loopCount: loopCount, in: directory)
            let expectedHeader = try ASCIIGIFDecoder().containerHeader(ofGIFAt: controlURL)
            let header = try ASCIIGIFDecoder().containerHeader(ofGIFAt: url)
            #expect(header.frameCount == count)
            #expect(header.frameCount == expectedHeader.frameCount)
            #expect(header.loopCount == expectedHeader.loopCount)
            #expect(header.canvasSize == expectedHeader.canvasSize)
            #expect(report.loopCount == loopCount)
            #expect(try unclampedDelays(url) == unclampedDelays(controlURL))
            let controlReport = try ASCIIGIFEncoder().write(frames, loopCount: loopCount, to: controlURL)
            #expect(report.subFloorDelayCount == controlReport.subFloorDelayCount)
            #expect(report.minDelay == controlReport.minDelay)
        }

        // Order and alpha against the control. Colour is a registered readout,
        // not a gate assertion: see recordColourReadout.
        let controlURL = try control(frames, loopCount: 0, in: directory)
        let (url, _) = try chunked(frames, chunkSize: chunkSize, loopCount: 0, in: directory)
        let controlDecoded = try decodedFrames(controlURL)
        let decoded = try decodedFrames(url)
        try #require(decoded.count == count && controlDecoded.count == count)
        for index in 0..<count {
            let alpha = stride(from: 3, to: decoded[index].count, by: 4).map { decoded[index][$0] }
            let controlAlpha = stride(from: 3, to: controlDecoded[index].count, by: 4).map { controlDecoded[index][$0] }
            #expect(alpha == controlAlpha, "frame \(index): decoded alpha differs from the current encoder")
        }
    }

    /// Opt-in AC#2 colour readout (registered rule in protocol.json): per frame,
    /// MAE of the chunked decode against the source must not exceed
    /// 1.1 x the current encoder's MAE + 0.5, over pixels opaque in both.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ASKI4_COLOUR_REPORT"] != nil))
    func recordColourReadout() throws {
        let reportPath = try #require(ProcessInfo.processInfo.environment["ASKI4_COLOUR_REPORT"])
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var rows: [[String: String]] = []
        for fixture in Fixture.allCases {
            for chunkSize in [1, 4, 8, 16] {
                let count = 2 * chunkSize + 3
                let frames = Self.frames(fixture, count: count)
                let controlDecoded = try decodedFrames(control(frames, loopCount: 0, in: directory))
                let decoded = try decodedFrames(chunked(frames, chunkSize: chunkSize, loopCount: 0, in: directory).0)
                for index in 0..<count {
                    let source = rgba(frames[index].image)
                    let opaque = stride(from: 0, to: source.count, by: 4).filter {
                        source[$0 + 3] == 255 && decoded[index][$0 + 3] == 255 && controlDecoded[index][$0 + 3] == 255
                    }.count
                    let error = meanAbsoluteError(decoded[index], source)
                    let controlError = meanAbsoluteError(controlDecoded[index], source)
                    rows.append([
                        "fixture": fixture.rawValue, "chunkSize": "\(chunkSize)", "frames": "\(count)",
                        "frame": "\(index)", "opaquePixelsInAll": "\(opaque)",
                        "chunkedMAE": "\(error)", "controlMAE": "\(controlError)",
                        "chunkedVsControlMAE": "\(meanAbsoluteError(decoded[index], controlDecoded[index]))",
                        "withinTolerance": "\(error <= 1.1 * controlError + 0.5)",
                    ])
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(to: URL(fileURLWithPath: reportPath), options: .withoutOverwriting)
    }

    @Test func laterChunksCarryLocalColourTables() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (url, _) = try chunked(Self.frames(.manyColors, count: 9), chunkSize: 4, loopCount: 0, in: directory)
        let layout = try GIFChunkLayout(Data(contentsOf: url), chunk: 0)
        #expect(layout.frames.count == 9)
        #expect(layout.frames.prefix(4).allSatisfy { !$0.hasLocalTable })
        #expect(layout.frames.dropFirst(4).allSatisfy { $0.hasLocalTable })
        #expect(layout.applicationExtensions.count == 1)
    }

    /// Without the boundary rule the opaque chunk's disposal-1 last frame shows
    /// through the next chunk's transparent pixels.
    @Test func opaqueChunkBeforeTransparentFrameIsReencodedWithDisposal2() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let opaque = (0..<3).map { i in Self.image { x, _ in (UInt8(60 * i), UInt8(x * 5), 40, 255) } }
        let clear = Self.image { x, _ in x < 24 ? (0, 0, 0, 0) : (30, 30, 200, 255) }
        let frames = (opaque + [clear]).map { RenderedGIFFrame(image: $0, delay: 0.1) }
        let (url, _) = try chunked(frames, chunkSize: 3, loopCount: 0, in: directory)
        let layout = try GIFChunkLayout(Data(contentsOf: url), chunk: 0)
        #expect(layout.frames.map(\.disposal) == [1, 1, 2, 2])
        #expect(layout.frames[2].coversCanvas(layout))
        let decoded = try decodedFrames(url)
        let controlDecoded = try decodedFrames(control(frames, loopCount: 0, in: directory))
        let alpha = stride(from: 3, to: decoded[3].count, by: 4).map { decoded[3][$0] }
        let controlAlpha = stride(from: 3, to: controlDecoded[3].count, by: 4).map { controlDecoded[3][$0] }
        #expect(alpha == controlAlpha)
        #expect(alpha.contains(0))

        // The unpatched join, built from the same chunks, leaks: the instrument
        // can see the failure the rule prevents.
        let first = try #require(ChunkedGIFWriter.imageIOChunk(Array(frames[0..<3]), loopCount: 0))
        let second = try #require(ChunkedGIFWriter.imageIOChunk([frames[3]], loopCount: 0))
        let firstLayout = try GIFChunkLayout(first, chunk: 1)
        let secondLayout = try GIFChunkLayout(second, chunk: 2)
        var naive = first.subdata(in: 0..<firstLayout.trailerOffset)
        naive.append(secondLayout.localTableBytes(for: secondLayout.frames[0], in: second))
        naive.append(0x3B)
        let naiveURL = directory.appendingPathComponent("naive.gif")
        try naive.write(to: naiveURL)
        let naiveFrame = try decodedFrames(naiveURL)[3]
        let naiveAlpha = stride(from: 3, to: naiveFrame.count, by: 4).map { naiveFrame[$0] }
        #expect(naiveAlpha != controlAlpha)
    }

    // MARK: AC#3: failures abort and clean the staging directory

    private func stagingEntries(_ directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("aski-gif-staging") }
    }

    @Test(arguments: [false, true])
    func failedChunkAbortsAndRemovesStaging(existing: Bool) throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        let sentinel = Data("existing destination".utf8)
        if existing { try sentinel.write(to: url) }
        var calls = 0
        let writer = try ChunkedGIFWriter(chunkSize: 2, loopCount: 0, to: url) { frames, loop in
            calls += 1
            return calls == 2 ? nil : ChunkedGIFWriter.imageIOChunk(frames, loopCount: loop)
        }
        let frames = Self.frames(.opaqueMoving, count: 6)
        try writer.append(frames[0])
        try writer.append(frames[1])
        #expect(try stagingEntries(directory).count == 1)
        try writer.append(frames[2])
        #expect(throws: ChunkedGIFWriter.JoinError.chunkEncodeFailed(chunk: 2)) { try writer.append(frames[3]) }
        #expect(try stagingEntries(directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: writer.stagingDirectory.path))
        #expect(throws: ChunkedGIFWriter.JoinError.writerClosed) { try writer.append(frames[4]) }
        #expect(throws: ChunkedGIFWriter.JoinError.writerClosed) { try writer.finish() }
        if existing {
            #expect(try Data(contentsOf: url) == sentinel)
        } else {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func failedFinalChunkAbortsInFinish() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        var calls = 0
        let writer = try ChunkedGIFWriter(chunkSize: 4, loopCount: 0, to: url) { frames, loop in
            calls += 1
            return calls == 2 ? nil : ChunkedGIFWriter.imageIOChunk(frames, loopCount: loop)
        }
        for frame in Self.frames(.alphaIsland, count: 6) { try writer.append(frame) }
        #expect(throws: ChunkedGIFWriter.JoinError.chunkEncodeFailed(chunk: 2)) { try writer.finish() }
        #expect(try stagingEntries(directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func malformedChunkAbortsAndRemovesStaging() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        var calls = 0
        let writer = try ChunkedGIFWriter(chunkSize: 1, loopCount: 0, to: url) { frames, loop in
            calls += 1
            guard calls == 2, var data = ChunkedGIFWriter.imageIOChunk(frames, loopCount: loop) else {
                return ChunkedGIFWriter.imageIOChunk(frames, loopCount: loop)
            }
            data.append(0x00)  // bytes after the trailer
            return data
        }
        let frames = Self.frames(.manyColors, count: 2)
        try writer.append(frames[0])
        #expect(throws: ChunkedGIFWriter.JoinError.self) { try writer.append(frames[1]) }
        #expect(try stagingEntries(directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func canvasMismatchAbortsAndRemovesStaging() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        let writer = try ChunkedGIFWriter(chunkSize: 1, loopCount: 0, to: url)
        try writer.append(RenderedGIFFrame(image: Self.image { _, _ in (1, 2, 3, 255) }, delay: 0.1))
        let other = Self.image(width: 20, height: 10) { _, _ in (1, 2, 3, 255) }
        #expect(throws: ChunkedGIFWriter.JoinError.canvasMismatch(chunk: 2)) {
            try writer.append(RenderedGIFFrame(image: other, delay: 0.1))
        }
        #expect(try stagingEntries(directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func emptyAndInvalidInputsLeaveNoStaging() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        let writer = try ChunkedGIFWriter(chunkSize: 4, loopCount: 0, to: url)
        #expect(throws: GIFEncodeError.self) { try writer.finish() }
        #expect(throws: ChunkedGIFWriter.JoinError.invalidChunkSize(0)) {
            _ = try ChunkedGIFWriter(chunkSize: 0, loopCount: 0, to: url)
        }
        #expect(throws: GIFEncodeError.self) { _ = try ChunkedGIFWriter(chunkSize: 4, loopCount: 32768, to: url) }
        #expect(try stagingEntries(directory).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// While the writer is alive, the destination's directory holds only the
    /// owned staging directory, and that holds only the joined file.
    @Test func onlyTheJoinedFileIsStagedWhileEncoding() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        let writer = try ChunkedGIFWriter(chunkSize: 2, loopCount: 0, to: url)
        for frame in Self.frames(.alphaStripes, count: 5) {
            try writer.append(frame)
            let parent = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(parent == [writer.stagingDirectory.lastPathComponent])
            let staged = try FileManager.default.contentsOfDirectory(atPath: writer.stagingDirectory.path)
            #expect(staged == ["joined.gif"])
        }
        try writer.finish()
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["out.gif"])
    }

    @Test func finishReplacesAnExistingDestination() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("out.gif")
        try Data("old".utf8).write(to: url)
        let frames = Self.frames(.renderedOpaque, count: 3)
        let writer = try ChunkedGIFWriter(chunkSize: 8, loopCount: 0, to: url)
        for frame in frames { try writer.append(frame) }
        try writer.finish()
        let expected = try Data(contentsOf: control(frames, loopCount: 0, in: directory))
        #expect(try Data(contentsOf: url) == expected)
        #expect(try stagingEntries(directory).isEmpty)
    }
}
