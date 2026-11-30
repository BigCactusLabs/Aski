import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import Aski
@testable import AskiMotionLab

/// Opt-in ASKI-4 AC#1 evidence for the 2026-11-30 chunked-join arm, using the
/// frozen 2026-11-13 provider fixture: a distinct immutable 640 x 360 RGBA8
/// payload per frame whose release callback updates a locked counter. Provider
/// releases cannot observe ImageIO's internal copies; pair with process RSS.
@Suite struct AskiChunkedGIFProviderLifetimeTests {
    private static let footprintLimit: UInt64 = 4 * 1024 * 1024 * 1024

    @Test(.enabled(if: ProcessInfo.processInfo.environment["ASKI_GIF_CHUNK_PROVIDER_LIFETIME"] == "1"))
    func captureChunkedProviderLifetime() throws {
        let reportPath = try #require(ProcessInfo.processInfo.environment["ASKI_GIF_CHUNK_PROVIDER_REPORT"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var runs: [ChunkProviderRun] = []
        for frameCount in [24, 240, 1200] {
            for chunkSize in [nil, 1, 4, 8, 16] as [Int?] {
                let counter = ChunkProviderCounter()
                let mode = chunkSize.map { "chunked-k\($0)" } ?? "control"
                let output = directory.appendingPathComponent("\(mode)-\(frameCount).gif")
                var samples = try autoreleasepool {
                    try encode(count: frameCount, chunkSize: chunkSize, counter: counter, output: output)
                }
                samples.append(counter.snapshot(stage: "afterSessionReleased", appended: frameCount))
                runs.append(
                    ChunkProviderRun(
                        mode: mode, chunkSize: chunkSize, frameCount: frameCount, width: 640, height: 360,
                        bytesPerRow: 640 * 4, samples: samples
                    ))
                try? FileManager.default.removeItem(at: output)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(ChunkProviderReport(schemaVersion: 1, runs: runs))
            .write(to: URL(fileURLWithPath: reportPath), options: .withoutOverwriting)
    }

    private func checkFootprint() throws {
        let footprint = GIFChunkCapture.footprintBytes()
        if footprint > Self.footprintLimit {
            throw ChunkProviderAbort(footprint: footprint)
        }
    }

    private func encode(
        count: Int, chunkSize: Int?, counter: ChunkProviderCounter, output: URL
    ) throws -> [ChunkProviderSample] {
        var samples = [counter.snapshot(stage: "initial", appended: 0)]
        if let chunkSize {
            let writer = try ChunkedGIFWriter(chunkSize: chunkSize, loopCount: 0, to: output)
            for index in 0..<count {
                try autoreleasepool { try writer.append(makeFrame(index: index, counter: counter)) }
                samples.append(counter.snapshot(stage: "afterAppend", appended: index + 1))
                try checkFootprint()
            }
            samples.append(counter.snapshot(stage: "preFinalize", appended: count))
            let report = try autoreleasepool { try writer.finish() }
            #expect(report.framesWritten == count)
            samples.append(counter.snapshot(stage: "afterFinish", appended: count))
        } else {
            // Control: the production batch encoder over a retained array.
            var frames: [RenderedGIFFrame] = []
            for index in 0..<count {
                frames.append(autoreleasepool { makeFrame(index: index, counter: counter) })
                samples.append(counter.snapshot(stage: "afterAppend", appended: index + 1))
                try checkFootprint()
            }
            samples.append(counter.snapshot(stage: "preFinalize", appended: count))
            let report = try autoreleasepool { try ASCIIGIFEncoder().write(frames, loopCount: 0, to: output) }
            #expect(report.framesWritten == count)
            samples.append(counter.snapshot(stage: "afterFinish", appended: count))
            frames.removeAll()
            samples.append(counter.snapshot(stage: "afterArrayReleased", appended: count))
        }
        return samples
    }

    private func makeFrame(index: Int, counter: ChunkProviderCounter) -> RenderedGIFFrame {
        let payload = ChunkProviderPayload(width: 640, height: 360, index: index, counter: counter)
        let info = Unmanaged.passRetained(payload).toOpaque()
        // The C callback owns one retained payload. It captures no Swift state;
        // payload deinit frees immutable storage and updates a locked counter.
        let provider = CGDataProvider(
            dataInfo: info, data: payload.storage, size: payload.byteCount,
            releaseData: { info, _, _ in
                guard let info else { return }
                Unmanaged<ChunkProviderPayload>.fromOpaque(info).release()
            }
        )!
        let image = CGImage(
            width: 640, height: 360, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 640 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        return RenderedGIFFrame(image: image, delay: 0.04)
    }
}

private struct ChunkProviderAbort: Error, CustomStringConvertible {
    let footprint: UInt64
    var description: String { "phys_footprint \(footprint) exceeded the 4 GiB abort limit" }
}

private struct ChunkProviderReport: Encodable {
    let schemaVersion: Int
    let runs: [ChunkProviderRun]
}

private struct ChunkProviderRun: Encodable {
    let mode: String
    let chunkSize: Int?
    let frameCount: Int
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let samples: [ChunkProviderSample]
}

private struct ChunkProviderSample: Encodable {
    let stage: String
    let appended: Int
    let created: Int
    let released: Int
    let liveCount: Int
    let maxLiveCount: Int
    let liveBytes: Int
    let maxLiveBytes: Int
}

/// Test-owned, synchronously locked because ImageIO may release a provider on
/// another thread.
private final class ChunkProviderCounter {
    private let lock = NSLock()
    private var created = 0
    private var released = 0
    private var liveBytes = 0
    private var maxLiveCount = 0
    private var maxLiveBytes = 0

    func add(bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        created += 1
        liveBytes += bytes
        maxLiveCount = max(maxLiveCount, created - released)
        maxLiveBytes = max(maxLiveBytes, liveBytes)
    }

    func release(bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        released += 1
        liveBytes -= bytes
    }

    func snapshot(stage: String, appended: Int) -> ChunkProviderSample {
        lock.lock()
        defer { lock.unlock() }
        return ChunkProviderSample(
            stage: stage, appended: appended, created: created, released: released,
            liveCount: created - released, maxLiveCount: maxLiveCount,
            liveBytes: liveBytes, maxLiveBytes: maxLiveBytes
        )
    }
}

/// The frozen 2026-11-13 payload: R=(x+index)%256 G=(y+index)%256 B=index%256 A=255.
private final class ChunkProviderPayload {
    let storage: UnsafeMutableRawPointer
    let byteCount: Int
    private let counter: ChunkProviderCounter

    init(width: Int, height: Int, index: Int, counter: ChunkProviderCounter) {
        byteCount = width * height * 4
        storage = .allocate(byteCount: byteCount, alignment: 16)
        self.counter = counter
        let bytes = storage.bindMemory(to: UInt8.self, capacity: byteCount)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8((x + index) % 256)
                bytes[offset + 1] = UInt8((y + index) % 256)
                bytes[offset + 2] = UInt8(index % 256)
                bytes[offset + 3] = 255
            }
        }
        counter.add(bytes: byteCount)
    }

    deinit {
        storage.deallocate()
        counter.release(bytes: byteCount)
    }
}
