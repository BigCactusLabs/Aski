import os

/// One process-wide lock around Core Graphics raster loops that draw antialiased or
/// translucent content into a bitmap context (ASKI-112).
///
/// On macOS 27.2.1, the only release measured (see the ASKI-112 diagnosis note), two
/// threads that draw antialiased glyphs, antialiased paths or translucent fills into
/// separate bitmap contexts at the same time can corrupt each other's pixels; serial
/// drawing is exact. Every Aski site that draws such content holds this lock for its
/// raster loop, so concurrent Aski renders stay byte-identical to serial ones. Core
/// Image stages, image conversion and encoding run outside it.
///
/// The lock is not recursive: a locked region must not call another locked region.
/// Debug builds check this before acquiring.
internal enum RasterDrawLock {
    private static let lock = OSAllocatedUnfairLock()

    static func withLock<Result>(_ body: () throws -> Result) rethrows -> Result {
        #if DEBUG
            lock.precondition(.notOwner)
        #endif
        return try lock.withLockUnchecked(body)
    }
}
