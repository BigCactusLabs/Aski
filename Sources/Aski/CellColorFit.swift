import CoreGraphics
import simd

/// Per-cell colour fit for full-colour renders (ASKI-107). Research SPI: the
/// decisive measurement was FAIL (see
/// `docs/Research/2026-12-07-aski107-fullcolor-fit-verdict.md`), so the fit is
/// not an ordinary option and is reached only through `@_spi(AskiResearch)`
/// and `aski lab color fullcolor-baseline --cell-color-fit`.
///
/// By default a cell's glyph is drawn in the cell's source colour on one flat
/// background, so a rendered cell's average is mostly the background: a
/// default `fullColor` render keeps well under a fifth of a bright photo's
/// light. With a fit set on ``ASCIIConverter/cellColorFit``, the converter
/// solves each cell for a glyph colour and a ground colour so that the glyph
/// drawn over the ground averages, in linear light, to the cell's colour.
///
/// The glyph colour replaces ``ASCIICell/displayColor``; in ``Ground/perCell``
/// mode the ground colours are stored in the grid's ``ASCIIGrid/cellGrounds``
/// table, and the image renderers paint each one behind its glyph. Consumers
/// that draw the grid themselves read both from the grid. Grid transforms other
/// than the ones that table's documentation lists drop the grounds.
///
/// The solver measures how much of the cell the picked glyph covers by
/// rasterizing it with ``font`` in the cell the image renderer draws (see
/// ``preserveSourceAspect``), so pass the font and aspect you render with. It
/// keeps the glyph at least 0.10 brighter than its ground in OKLab lightness.
/// Where that floor and the exact cell average cannot both hold (a glyph in a
/// highlight, or a glyph in a near-black cell), the floor wins and the cell
/// average moves.
///
/// The solver assumes every cell is opaque, so a cell whose alpha or mask
/// coverage is below 1 does not keep its mean. The effects raster path always
/// draws cells 1.2 em tall, so a grid fitted with `preserveSourceAspect: true`
/// and rendered through effects has a glyph coverage the solver did not assume.
///
/// Fitted colours are continuous: with a palette other than
/// ``BuiltInPalette/fullColor`` they are not palette entries. The fit applies to
/// ``ASCIIConverter/convert(_:columns:mask:)``; the animation and video paths do
/// not run it.
@_spi(AskiResearch)
public struct CellColorFit: Sendable {
    /// Where the glyph is drawn.
    public enum Ground: Sendable {
        /// Every cell gets its own ground colour, stored in
        /// ``ASCIIGrid/cellGrounds``. The image renderers fill each cell with it
        /// and draw the glyph on top, clipped to the cell.
        case perCell
        /// Every cell is drawn on this one colour, which the caller paints (for
        /// example as the render's background). Only the glyph colour is fitted
        /// and ``ASCIIGrid/cellGrounds`` stays `nil`. The colour's alpha is
        /// ignored; a colour that cannot be converted to the grid's colour space
        /// is treated as black. A glyph covers only part of its cell, so this
        /// mode cannot reach a light cell's average on a dark ground.
        case flat(CGColor)
    }

    /// Per-cell or flat ground. Default ``Ground/perCell``.
    public var ground: Ground

    /// The font the grid will be rendered with. Only its glyph outlines are
    /// used; the point size does not change the fit.
    public var font: ASCIIFont

    /// The `preserveSourceAspect` value the grid will be rendered with. It sets
    /// the rendered cell's height and therefore how much of it a glyph covers.
    public var preserveSourceAspect: Bool

    public init(ground: Ground = .perCell, font: ASCIIFont, preserveSourceAspect: Bool = false) {
        self.ground = ground
        self.font = font
        self.preserveSourceAspect = preserveSourceAspect
    }
}

/// How the fit resolved one cell. Research-only: `aski lab color
/// fullcolor-baseline` reports the shares (ASKI-107).
@_spi(AskiResearch)
public enum CellColorFitOutcome: Sendable, Hashable {
    /// The glyph has no ink; the cell is ground only.
    case blank
    /// The cell average is kept and the contrast floor was not binding.
    case exact
    /// The contrast floor was binding; the glyph and ground were moved apart
    /// along the line that keeps the cell average, which is kept.
    case floorBinding
    /// The floor or the gamut could not be met with the exact cell average, so
    /// the average moved.
    case drifted
    /// Flat ground only: no glyph colour reaches the floor above the ground.
    case floorUnmet
}

/// The per-cell two-colour solve behind `CellColorFit`. All colours are linear
/// light in the grid's gamut, each channel in `0...1`.
internal enum CellColorFitSolver {
    /// Minimum OKLab lightness by which the glyph colour exceeds the ground
    /// colour (ASKI-107 ruling of 2026-12-07).
    static let contrastFloor: Float = 0.10
    /// Glyph coverage at or below this is a blank glyph.
    static let blankCoverage: Float = 1e-6
    /// Glyph coverage at or above this hides the ground entirely.
    static let fullCoverage: Float = 1 - 1e-6
    /// A cell whose realized average misses the target by more than this on any
    /// channel is reported as drifted.
    static let driftTolerance: Float = 1e-3
    static let bisectionSteps = 32
    static let compositionIterations = 8

    /// The rendered coverage of one glyph: the distribution of its per-pixel
    /// antialiasing alpha over the cell.
    struct Coverage: Sendable {
        /// Distinct alpha values and the share of the cell's pixels at each.
        let alphas: [Float]
        let weights: [Float]
        /// Mean alpha: the share of the cell the glyph covers.
        let mean: Float

        init(alphas: [Float], weights: [Float]) {
            var kept: [Float] = []
            var keptWeights: [Float] = []
            var total: Float = 0
            for (alpha, weight) in zip(alphas, weights) where alpha.isFinite && weight.isFinite && weight > 0 {
                kept.append(min(max(alpha, 0), 1))
                keptWeights.append(weight)
                total += weight
            }
            if total > 0 {
                self.alphas = kept
                self.weights = keptWeights.map { $0 / total }
            } else {
                self.alphas = [0]
                self.weights = [1]
            }
            var mean: Float = 0
            for (alpha, weight) in zip(self.alphas, self.weights) { mean += alpha * weight }
            self.mean = mean
        }
    }

    struct Result: Equatable {
        let glyph: SIMD3<Float>
        /// `nil` in flat-ground mode.
        let ground: SIMD3<Float>?
        let outcome: CellColorFitOutcome
    }

    /// - Parameters:
    ///   - mean: the cell's target colour.
    ///   - structure: the least-squares glyph-minus-ground difference from the
    ///     source, `Cov(alpha, source) / Var(alpha)` per channel; zero when the
    ///     source carries none.
    ///   - pinnedGround: the flat ground, or `nil` for a per-cell ground.
    ///   - encodedComposition: whether the renderer mixes glyph edges in the
    ///     transfer-encoded space (`encodedDisplay8Bit`) rather than in linear light.
    ///   - lightness: OKLab L of a linear colour in the grid's gamut.
    static func solve(
        mean rawMean: SIMD3<Float>,
        structure rawStructure: SIMD3<Float>,
        coverage: Coverage,
        pinnedGround rawGround: SIMD3<Float>?,
        encodedComposition: Bool,
        lightness: (SIMD3<Float>) -> Float
    ) -> Result {
        let mean = sanitizedColor(rawMean)
        let structure = SIMD3<Float>(
            rawStructure.x.isFinite ? rawStructure.x : 0,
            rawStructure.y.isFinite ? rawStructure.y : 0,
            rawStructure.z.isFinite ? rawStructure.z : 0
        )
        let pinned = rawGround.map(sanitizedColor)
        let k = coverage.mean
        guard k.isFinite, k > blankCoverage else {
            return Result(glyph: mean, ground: pinned == nil ? mean : nil, outcome: .blank)
        }

        // The renderer's realized mix differs from the linear model at
        // antialiased pixels under encoded composition. Fold that into a
        // per-channel effective coverage and re-solve until it settles.
        var kappa = SIMD3<Float>(repeating: k)
        var solved = solveLinear(
            mean: mean, structure: structure, kappa: kappa, pinned: pinned, lightness: lightness)
        if encodedComposition {
            for _ in 0..<compositionIterations {
                var next = kappa
                for channel in 0..<3 {
                    let glyph = solved.glyph[channel]
                    let ground = solved.ground[channel]
                    guard abs(glyph - ground) > 1e-5 else { continue }
                    let realized = realizedMean(glyph: glyph, ground: ground, coverage: coverage, encoded: true)
                    let effective = (realized - ground) / (glyph - ground)
                    if effective.isFinite { next[channel] = min(max(effective, blankCoverage), 1) }
                }
                if next == kappa { break }
                kappa = next
                solved = solveLinear(
                    mean: mean, structure: structure, kappa: kappa, pinned: pinned, lightness: lightness)
            }
        }

        var outcome = solved.outcome
        if outcome != .floorUnmet {
            for channel in 0..<3 {
                let realized = realizedMean(
                    glyph: solved.glyph[channel], ground: solved.ground[channel], coverage: coverage,
                    encoded: encodedComposition)
                if abs(realized - mean[channel]) > driftTolerance {
                    outcome = .drifted
                }
            }
        }
        return Result(glyph: solved.glyph, ground: pinned == nil ? solved.ground : nil, outcome: outcome)
    }

    /// The cell average the renderer produces for one channel.
    static func realizedMean(glyph: Float, ground: Float, coverage: Coverage, encoded: Bool) -> Float {
        guard encoded else { return ground + coverage.mean * (glyph - ground) }
        let glyphEncoded = ColorConversion.sRGBEncode(glyph)
        let groundEncoded = ColorConversion.sRGBEncode(ground)
        var sum: Float = 0
        for (alpha, weight) in zip(coverage.alphas, coverage.weights) {
            sum += weight * ColorConversion.sRGBDecode(alpha * glyphEncoded + (1 - alpha) * groundEncoded)
        }
        return sum
    }

    private struct LinearSolution {
        let glyph: SIMD3<Float>
        let ground: SIMD3<Float>
        let outcome: CellColorFitOutcome
    }

    /// The solve under the linear mixing model `ground + kappa * (glyph - ground)`.
    private static func solveLinear(
        mean: SIMD3<Float>,
        structure: SIMD3<Float>,
        kappa: SIMD3<Float>,
        pinned: SIMD3<Float>?,
        lightness: (SIMD3<Float>) -> Float
    ) -> LinearSolution {
        func separation(_ glyph: SIMD3<Float>, _ ground: SIMD3<Float>) -> Float {
            lightness(glyph) - lightness(ground)
        }

        if let ground = pinned {
            // Flat ground: the glyph alone carries the cell average.
            var glyph = SIMD3<Float>()
            for channel in 0..<3 {
                glyph[channel] = (mean[channel] - (1 - kappa[channel]) * ground[channel]) / kappa[channel]
            }
            var outcome: CellColorFitOutcome = .exact
            let clamped = sanitizedColor(glyph)
            if clamped != glyph { outcome = .drifted }
            glyph = clamped
            if separation(glyph, ground) < contrastFloor {
                if separation(SIMD3(repeating: 1), ground) < contrastFloor {
                    return LinearSolution(glyph: SIMD3(repeating: 1), ground: ground, outcome: .floorUnmet)
                }
                glyph = brightened(glyph, toLightnessAbove: lightness(ground) + contrastFloor, lightness: lightness)
                outcome = .drifted
            }
            return LinearSolution(glyph: glyph, ground: ground, outcome: outcome)
        }

        if kappa.min() >= fullCoverage {
            // The glyph hides the ground, so the glyph alone is the cell
            // average and the ground is free: darken it to the floor.
            if lightness(mean) >= contrastFloor {
                let ground = darkened(mean, toLightnessBelow: lightness(mean) - contrastFloor, lightness: lightness)
                return LinearSolution(glyph: mean, ground: ground, outcome: .exact)
            }
            let glyph = brightened(mean, toLightnessAbove: contrastFloor, lightness: lightness)
            return LinearSolution(glyph: glyph, ground: SIMD3(repeating: 0), outcome: .drifted)
        }

        // Per-cell ground. For each channel, the glyph values that keep the cell
        // average exactly with both colours in gamut form an interval; the ground
        // follows from the glyph.
        var lower = SIMD3<Float>()
        var upper = SIMD3<Float>()
        for channel in 0..<3 {
            let k = kappa[channel]
            let m = mean[channel]
            if k >= fullCoverage {
                lower[channel] = m
                upper[channel] = m
            } else {
                lower[channel] = max(0, (m - (1 - k)) / k)
                upper[channel] = min(1, m / k)
            }
        }
        func ground(for glyph: SIMD3<Float>) -> SIMD3<Float> {
            var result = SIMD3<Float>()
            for channel in 0..<3 {
                let k = kappa[channel]
                result[channel] = k >= fullCoverage ? mean[channel] : (mean[channel] - k * glyph[channel]) / (1 - k)
            }
            return sanitizedColor(result)
        }

        var desired = SIMD3<Float>()
        for channel in 0..<3 {
            desired[channel] = min(
                max(mean[channel] + (1 - kappa[channel]) * structure[channel], lower[channel]), upper[channel])
        }
        if separation(desired, ground(for: desired)) >= contrastFloor {
            return LinearSolution(glyph: desired, ground: ground(for: desired), outcome: .exact)
        }

        // Floor binding: move the glyph toward the brightest exact-average glyph
        // (and so the ground toward the darkest). The separation widens
        // monotonically and the cell average stays exact.
        func widened(_ t: Float) -> SIMD3<Float> { desired + t * (upper - desired) }
        if separation(upper, ground(for: upper)) >= contrastFloor {
            var low: Float = 0
            var high: Float = 1
            for _ in 0..<bisectionSteps {
                let mid = (low + high) / 2
                let candidate = widened(mid)
                if separation(candidate, ground(for: candidate)) >= contrastFloor { high = mid } else { low = mid }
            }
            let glyph = widened(high)
            return LinearSolution(glyph: glyph, ground: ground(for: glyph), outcome: .floorBinding)
        }

        // The floor cannot hold with the exact average: keep the floor and let
        // the average move. Raise the glyph first (its error is weighted by its
        // small coverage), then darken the ground.
        var glyph = upper
        var groundColor = ground(for: glyph)
        let target = lightness(groundColor) + contrastFloor
        if lightness(SIMD3(repeating: 1)) >= target {
            glyph = brightened(glyph, toLightnessAbove: target, lightness: lightness)
        } else {
            glyph = SIMD3(repeating: 1)
            groundColor = darkened(groundColor, toLightnessBelow: lightness(glyph) - contrastFloor, lightness: lightness)
        }
        return LinearSolution(glyph: glyph, ground: groundColor, outcome: .drifted)
    }

    /// The least-brightened version of `color` whose lightness reaches
    /// `target`: scale up toward the gamut edge keeping chromaticity, then mix
    /// toward white. Lightness rises monotonically along that path.
    private static func brightened(
        _ color: SIMD3<Float>, toLightnessAbove target: Float, lightness: (SIMD3<Float>) -> Float
    ) -> SIMD3<Float> {
        guard lightness(color) < target else { return color }
        let peak = color.max()
        let atEdge = peak > 0 ? color / peak : color
        func path(_ s: Float) -> SIMD3<Float> {
            if s <= 0.5 {
                return color + (s * 2) * (atEdge - color)
            }
            return atEdge + ((s - 0.5) * 2) * (SIMD3(repeating: 1) - atEdge)
        }
        var low: Float = 0
        var high: Float = 1
        for _ in 0..<bisectionSteps {
            let mid = (low + high) / 2
            if lightness(path(mid)) >= target { high = mid } else { low = mid }
        }
        return sanitizedColor(path(high))
    }

    /// The least-darkened version of `color` (scaled toward black) whose
    /// lightness is at most `target`.
    private static func darkened(
        _ color: SIMD3<Float>, toLightnessBelow target: Float, lightness: (SIMD3<Float>) -> Float
    ) -> SIMD3<Float> {
        guard lightness(color) > target else { return color }
        var low: Float = 0
        var high: Float = 1
        for _ in 0..<bisectionSteps {
            let mid = (low + high) / 2
            if lightness(color * (1 - mid)) <= target { high = mid } else { low = mid }
        }
        return sanitizedColor(color * (1 - high))
    }

    /// Clamps each channel to `0...1`; a non-finite channel becomes 0.
    static func sanitizedColor(_ color: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            color.x.isFinite ? min(max(color.x, 0), 1) : 0,
            color.y.isFinite ? min(max(color.y, 0), 1) : 0,
            color.z.isFinite ? min(max(color.z, 0), 1) : 0
        )
    }
}
