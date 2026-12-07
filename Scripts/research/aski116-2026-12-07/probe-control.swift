// ASKI-116 control probe: production has no noise cache. Copy into
// Tests/AskiTests with the harness for a control build only.
enum ASKI116CacheProbe {
    static let arm = "control"
    static let byteLimit: Int? = nil
    static func reset() {}
    static func snapshot() -> ASKI116CacheCounts? { nil }
}
