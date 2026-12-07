@testable import Aski

// ASKI-116 treatment probe: reads the candidate cache's counters. Copy into
// Tests/AskiTests with the harness for a treatment build only.
enum ASKI116CacheProbe {
    static let arm = "treatment"
    static let byteLimit: Int? = FallbackNoiseCache.byteLimit
    static func reset() { FallbackNoiseCache.removeAll() }
    static func snapshot() -> ASKI116CacheCounts? {
        let statistics = FallbackNoiseCache.statistics
        return ASKI116CacheCounts(
            hits: statistics.hits, misses: statistics.misses, evictions: statistics.evictions,
            bypassed: statistics.bypassed, retainedBytes: statistics.retainedBytes)
    }
}
