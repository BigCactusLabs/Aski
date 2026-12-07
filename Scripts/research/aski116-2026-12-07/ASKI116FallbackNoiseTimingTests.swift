import CoreGraphics
import CoreImage
import CryptoKit
import Darwin
import Foundation
import Testing
@testable import Aski

/// ASKI-116 harness. It lives in Scripts/research/aski116-2026-12-07/ and is
/// copied into Tests/AskiTests only for a replay, together with exactly one of
/// probe-control.swift or probe-treatment.swift; see that README.
///
/// Every workload runs as one block: the cache is emptied, then `warmups` and
/// `repetitions` calls run back to back, so no other workload's rasters share
/// the bound. Each workload owns a seed stream that no other workload touches.
/// Same-seed workloads repeat one fixed seed per effect entry; changing-seed
/// workloads draw a new seed for every entry of every call, so every lookup
/// misses. The treatment arm asserts the cache counts that this design implies.
@Suite(.serialized) struct ASKI116FallbackNoiseTimingTests {
    private static let outputDirectoryVariable = "ASKI116_OUTPUT_DIR"
    private static let runVariable = "ASKI116_RUN"
    private static let sizes: [(name: String, width: Int, height: Int)] = [("512x512", 512, 512), ("1920x1080", 1920, 1080)]
    /// Effect entries per chain; entry 0 is dust when present.
    private static let chains: [(name: String, entries: Int, effects: @Sendable ([UInt64]) -> [Effect])] = [
        ("dust", 1, { [.filmDust(intensity: 1, seed: $0[0])] }),
        ("grain", 1, { [.filmGrain(intensity: 1, seed: $0[0])] }),
        ("dust+grain", 2, { [.filmDust(intensity: 1, seed: $0[0]), .filmGrain(intensity: 1, seed: $0[1])] }),
    ]
    static let warmups = 3
    static let repetitions = 30

    struct Workload {
        let index: Int
        let path: String
        let size: (name: String, width: Int, height: Int)
        let chain: (name: String, entries: Int, effects: @Sendable ([UInt64]) -> [Effect])
        let seedMode: String

        /// Workload `index` owns seeds in [(index + 1) << 40, (index + 2) << 40).
        /// Same-seed calls use the first `entries` values; changing-seed call
        /// `call` uses two fresh values per call above them.
        func seeds(call: Int) -> [UInt64] {
            let base = UInt64(index + 1) << 40
            return (0..<chain.entries).map { entry in
                seedMode == "same" ? base + UInt64(entry) : base + 2 + 2 * UInt64(call) + UInt64(entry)
            }
        }

        var label: String { "\(path),\(size.name),\(chain.name),\(seedMode)" }
    }

    static var workloads: [Workload] {
        var result: [Workload] = []
        for path in ["fallback", "metal"] {
            for size in sizes {
                for chain in chains {
                    for seedMode in ["same", "changing"] {
                        result.append(Workload(index: result.count, path: path, size: size, chain: chain, seedMode: seedMode))
                    }
                }
            }
        }
        return result
    }

    /// The seed streams are pairwise disjoint across workloads and within each
    /// changing-seed workload. Runs in every replay, with no output variable.
    @Test func seedStreamsAreDisjoint() {
        let calls = Self.warmups + Self.repetitions
        var owner: [UInt64: Int] = [:]
        for workload in Self.workloads {
            var seen = Set<UInt64>()
            for call in 0..<calls {
                for seed in workload.seeds(call: call) {
                    if workload.seedMode == "changing" { #expect(seen.insert(seed).inserted, "\(workload.label) repeats \(seed)") }
                    if let other = owner[seed] { #expect(other == workload.index, "\(seed) shared by workloads \(other) and \(workload.index)") }
                    owner[seed] = workload.index
                }
            }
            if workload.seedMode == "same" { #expect(Set((0..<calls).flatMap { workload.seeds(call: $0) }).count == workload.chain.entries) }
        }
    }

    /// Timed run: writes <run>-timings.csv and <run>-counts.csv.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ASKI116_MODE"] == "timed"))
    func timedRun() throws { try run(timed: true) }

    /// Untimed validation run: no clock is read. Writes <run>-counts.csv and
    /// <run>-parity.csv, the SHA-256 of every output of every call in order.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ASKI116_MODE"] == "untimed"))
    func untimedRun() throws { try run(timed: false) }

    private func run(timed: Bool) throws {
        let environment = ProcessInfo.processInfo.environment
        let directory = try #require(environment[Self.outputDirectoryVariable])
        let runName = try #require(environment[Self.runVariable])
        try #require(directory.hasPrefix("/"), "Output needs an absolute directory")
        let prefix = URL(fileURLWithPath: directory).appendingPathComponent(runName).path
        let timingsPath = prefix + "-timings.csv"
        let countsPath = prefix + "-counts.csv"
        let parityPath = prefix + "-parity.csv"
        for path in timed ? [timingsPath, countsPath] : [countsPath, parityPath] {
            try #require(!FileManager.default.fileExists(atPath: path), "Output \(path) already exists")
        }
        #if DEBUG
            let configuration = "debug"
        #else
            let configuration = "release"
        #endif
        try #require(MetalSupport.supportsStitchableKernels(), "The metal arm needs a stitchable-kernel device")
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let arm = ASKI116CacheProbe.arm
        var timings = ["configuration,arm,path,size,chain,seedMode,repetition,ns"]
        var counts = ["configuration,arm,path,size,chain,seedMode,calls,lookups,hits,misses,evictions,bypassed,retainedBytesEnd,retainedBytesPeak,byteLimit,footprintBefore,footprintAfter"]
        var parity = ["path,size,chain,seedMode,call,seeds,width,height,sha256"]
        var sink = 0
        let calls = Self.warmups + Self.repetitions

        for workload in Self.workloads {
            let extent = CGRect(x: 0, y: 0, width: workload.size.width, height: workload.size.height)
            let input = try Self.makeInput(width: workload.size.width, height: workload.size.height, space: space)
            let context = EffectContext(
                workingColorSpace: WorkingColorSpace.extendedLinearSRGB,
                outputExtent: extent,
                renderColorSpace: .sRGB,
                deviceCapability: workload.path == "fallback" ? .reducedQuality(.metallibUnsupported) : .full
            )
            ASKI116CacheProbe.reset()
            let footprintBefore = Self.physFootprint()
            var peak = 0
            for call in 0..<calls {
                try autoreleasepool {
                    let seeds = workload.seeds(call: call)
                    let effects = EffectChain(workload.chain.effects(seeds))
                    let begin = timed ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0
                    let final = EffectsRenderEngine.runEffectChainSync(input, effects: effects, in: context)
                    let image = EffectsRenderEngine.shared.context.createCGImage(final, from: extent, format: .RGBA8, colorSpace: space)
                    let elapsed = timed ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - begin : 0
                    let rendered = try #require(image)
                    sink += rendered.width
                    if timed, call >= Self.warmups {
                        timings.append("\(configuration),\(arm),\(workload.label),\(call - Self.warmups),\(elapsed)")
                    }
                    if !timed {
                        let data = try #require(rendered.dataProvider?.data) as Data
                        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                        let seedText = seeds.map(String.init).joined(separator: "+")
                        parity.append("\(workload.label),\(call),\(seedText),\(rendered.width),\(rendered.height),\(digest)")
                    }
                    if let snapshot = ASKI116CacheProbe.snapshot() { peak = max(peak, snapshot.retainedBytes) }
                }
            }
            let footprintAfter = Self.physFootprint()
            let lookups = workload.path == "fallback" ? calls * workload.chain.entries : 0
            if let snapshot = ASKI116CacheProbe.snapshot(), let limit = ASKI116CacheProbe.byteLimit {
                try Self.checkCounts(snapshot, workload: workload, calls: calls, lookups: lookups, peak: peak, limit: limit)
                counts.append("\(configuration),\(arm),\(workload.label),\(calls),\(lookups),\(snapshot.hits),\(snapshot.misses),\(snapshot.evictions),\(snapshot.bypassed),\(snapshot.retainedBytes),\(peak),\(limit),\(footprintBefore),\(footprintAfter)")
            } else {
                // Control: no cache, so every fallback lookup builds a raster and nothing is retained.
                counts.append("\(configuration),\(arm),\(workload.label),\(calls),\(lookups),na,na,na,na,0,0,na,\(footprintBefore),\(footprintAfter)")
            }
        }
        #expect(sink > 0)
        if timed {
            try (timings.joined(separator: "\n") + "\n").write(toFile: timingsPath, atomically: true, encoding: .utf8)
        } else {
            try (parity.joined(separator: "\n") + "\n").write(toFile: parityPath, atomically: true, encoding: .utf8)
        }
        try (counts.joined(separator: "\n") + "\n").write(toFile: countsPath, atomically: true, encoding: .utf8)
    }

    /// The counts this design implies for the treatment cache. A failure here
    /// means the workload did not measure what its name says.
    private static func checkCounts(_ snapshot: ASKI116CacheCounts, workload: Workload, calls: Int, lookups: Int, peak: Int, limit: Int) throws {
        let rasterBytes = workload.size.width * workload.size.height * 4
        try #require(snapshot.bypassed == 0, "\(workload.label): bypassed")
        try #require(snapshot.hits + snapshot.misses == lookups, "\(workload.label): \(snapshot.hits + snapshot.misses) lookups, expected \(lookups)")
        try #require(peak <= limit && snapshot.retainedBytes <= limit, "\(workload.label): retained \(peak) above \(limit)")
        if workload.path == "metal" {
            try #require(snapshot.retainedBytes == 0 && snapshot.evictions == 0, "\(workload.label): metal path reached the cache")
        } else if workload.seedMode == "same" {
            // One miss per effect entry, then every lookup hits; nothing is evicted.
            try #require(snapshot.misses == workload.chain.entries, "\(workload.label): \(snapshot.misses) misses")
            try #require(snapshot.evictions == 0, "\(workload.label): \(snapshot.evictions) evictions")
            try #require(snapshot.retainedBytes == workload.chain.entries * rasterBytes)
        } else {
            // Every lookup misses; the bound holds limit / rasterBytes entries.
            let capacity = limit / rasterBytes
            try #require(snapshot.hits == 0, "\(workload.label): \(snapshot.hits) hits")
            try #require(snapshot.evictions == max(0, lookups - capacity), "\(workload.label): \(snapshot.evictions) evictions")
            try #require(snapshot.retainedBytes == min(lookups, capacity) * rasterBytes)
        }
    }

    private static func makeInput(width: Int, height: Int, space: CGColorSpace) throws -> CIImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let colors = [CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1), CGColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1)]
        let gradient = try #require(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        return CIImage(cgImage: try #require(context.makeImage()))
    }

    private static func physFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}

struct ASKI116CacheCounts {
    let hits: Int
    let misses: Int
    let evictions: Int
    let bypassed: Int
    let retainedBytes: Int
}
