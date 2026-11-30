import CoreGraphics
import CryptoKit
import Foundation

@_spi(AskiResearch) import Aski
import AskiToolSupport

/// Builds the ASKI-111 blinded review packet the ASKI-108 note registers: native
/// paired views of the four named Lovell portrait sky sites and paired native
/// renders of the 21 held-out `nasa-occupancy-v1` assets. Each pair's sides are
/// drawn from the system random generator. The key is written to its own file,
/// outside the packet directory, before anyone reviews the packet.
enum NearWhiteTaperPacket {
    /// A registered portrait site: the zero-query cell, then its nonzero neighbor
    /// to the right. Zero-based (row, column) on the frozen reference grid.
    struct Site: Sendable {
        let zeroRow: Int
        let zeroColumn: Int
        let nonzeroColumn: Int
    }

    static let portrait = "james-lovell-portrait"
    static let excluded: Set<String> = ["rcs-function-diagram", "spacecraft-attitude-diagram", portrait]
    static let sites: [Site] = [
        Site(zeroRow: 0, zeroColumn: 26, nonzeroColumn: 27),
        Site(zeroRow: 3, zeroColumn: 25, nonzeroColumn: 26),
        Site(zeroRow: 5, zeroColumn: 30, nonzeroColumn: 31),
        Site(zeroRow: 6, zeroColumn: 30, nonzeroColumn: 31),
    ]
    /// Cells shown on each side of a site pair, horizontally and vertically.
    static let siteColumnMargin = 6
    static let siteRowMargin = 2

    struct PacketError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Summary {
        let heldOut: [String]
        let portraitInvariants: NearWhiteTaper.Invariants
        let heldOutInvariantFailures: [String]
        let packetFiles: [(path: String, sha256: String)]
        let keySHA256: String
    }

    static func build(corpus: URL, output: URL, key: URL, createdAt: Date = Date()) throws -> Summary {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: output.path) else {
            throw PacketError(message: "output directory already exists: \(output.path)")
        }
        guard !fileManager.fileExists(atPath: key.path) else {
            throw PacketError(message: "key file already exists: \(key.path)")
        }
        guard !key.standardizedFileURL.path.hasPrefix(output.standardizedFileURL.path + "/") else {
            throw PacketError(message: "the key must be written outside the packet directory")
        }
        let assets = try fileManager.contentsOfDirectory(atPath: corpus.path)
            .filter { $0.hasSuffix(".jpg") }
            .map { String($0.dropLast(4)) }
            .sorted()
        let heldOut = assets.filter { !excluded.contains($0) }
        guard assets.contains(portrait), heldOut.count == 21 else {
            throw PacketError(
                message: "expected the portrait and 21 held-out assets in \(corpus.path), found \(heldOut.count)")
        }

        try fileManager.createDirectory(at: output, withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        var keySites: [[String: Any]] = []
        var keyHeldOut: [[String: Any]] = []
        var siteLocations: [String] = []
        var heldOutFailures: [String] = []

        // Portrait sites.
        let portraitURL = corpus.appendingPathComponent("\(portrait).jpg")
        let portraitImage = try DemoImageIO.loadImage(at: portraitURL.path)
        guard let portraitArm = NearWhiteTaper.arm(portraitImage) else {
            throw PacketError(message: "the frozen reference produced no grid for \(portrait)")
        }
        let portraitInvariants = portraitArm.invariants
        try autoreleasepool {
            let control = NearWhiteTaper.render(portraitArm.control)
            let treatment = NearWhiteTaper.render(portraitArm.treatment)
            guard NearWhiteTaper.pixelsEqual(control, FrozenRenderReference.render(portraitImage)) else {
                throw PacketError(message: "the portrait control does not match FrozenRenderReference.render")
            }
            let grid = portraitArm.control
            let geometry = portraitArm.geometry
            for (offset, site) in sites.enumerated() {
                let number = offset + 1
                let zero = site.zeroRow * grid.columns + site.zeroColumn
                let nonzero = site.zeroRow * grid.columns + site.nonzeroColumn
                guard portraitArm.zeroQuery[zero], !portraitArm.zeroQuery[nonzero] else {
                    throw PacketError(message: "site \(number) is not a zero to nonzero query pair on this host")
                }
                let rows = max(0, site.zeroRow - siteRowMargin)...min(grid.rows - 1, site.zeroRow + siteRowMargin)
                let firstColumn = max(0, site.zeroColumn - siteColumnMargin)
                let lastColumn = min(grid.columns - 1, site.nonzeroColumn + siteColumnMargin)
                let columns = firstColumn...lastColumn
                let renderRect = cellRect(
                    rows: rows, columns: columns,
                    xScale: Double(control.width) / Double(grid.columns),
                    yScale: Double(control.height) / Double(grid.rows),
                    width: control.width, height: control.height)
                let directory = output.appendingPathComponent("sites/site-\(number)")
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                let controlIsA = Bool.random(using: &generator)
                try writeCrop(controlIsA ? control : treatment, renderRect, to: directory.appendingPathComponent("A.png"))
                try writeCrop(controlIsA ? treatment : control, renderRect, to: directory.appendingPathComponent("B.png"))
                // Native source neighborhood, scaled through the sampling lattice
                // as the ASKI-108 protocol locates footprints.
                let sourceRect = cellRect(
                    rows: rows, columns: columns,
                    xScale: Double(geometry.cellWidth) * Double(portraitImage.width) / Double(geometry.thumbnailWidth),
                    yScale: Double(geometry.cellHeight) * Double(portraitImage.height)
                        / Double(geometry.thumbnailHeight),
                    width: portraitImage.width, height: portraitImage.height)
                try writeCrop(portraitImage, sourceRect, to: directory.appendingPathComponent("source.png"))
                let cellWidth = Double(control.width) / Double(grid.columns)
                let cellHeight = Double(control.height) / Double(grid.rows)
                let boundary = Int((Double(site.nonzeroColumn) * cellWidth).rounded(.down)) - Int(renderRect.minX)
                let top = Int((Double(site.zeroRow) * cellHeight).rounded(.down)) - Int(renderRect.minY)
                let bottom = Int((Double(site.zeroRow + 1) * cellHeight).rounded(.down)) - Int(renderRect.minY)
                siteLocations.append(
                    "Site \(number): crop \(Int(renderRect.width))x\(Int(renderRect.height)) px. The site is the "
                        + "boundary at x = \(boundary) px, between y = \(top) and \(bottom) px (origin at the top left).")
                keySites.append([
                    "site": number,
                    "cells": "(\(site.zeroRow),\(site.zeroColumn))->(\(site.zeroRow),\(site.nonzeroColumn))",
                    "A": controlIsA ? "control" : "treatment",
                    "B": controlIsA ? "treatment" : "control",
                ])
            }
        }

        // Held-out assets.
        for asset in heldOut {
            try autoreleasepool {
                let url = corpus.appendingPathComponent("\(asset).jpg")
                let image = try DemoImageIO.loadImage(at: url.path)
                guard let arm = NearWhiteTaper.arm(image) else {
                    throw PacketError(message: "the frozen reference produced no grid for \(asset)")
                }
                let invariants = arm.invariants
                if !invariants.passes { heldOutFailures.append(asset) }
                let control = NearWhiteTaper.render(arm.control)
                let treatment = NearWhiteTaper.render(arm.treatment)
                let directory = output.appendingPathComponent("held-out/\(asset)")
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                let controlIsA = Bool.random(using: &generator)
                try DemoImageIO.writePNG(
                    controlIsA ? control : treatment, to: directory.appendingPathComponent("A.png").path)
                try DemoImageIO.writePNG(
                    controlIsA ? treatment : control, to: directory.appendingPathComponent("B.png").path)
                try fileManager.copyItem(at: url, to: directory.appendingPathComponent("source.jpg"))
                keyHeldOut.append([
                    "asset": asset,
                    "A": controlIsA ? "control" : "treatment",
                    "B": controlIsA ? "treatment" : "control",
                    "taperedCells": invariants.taperedCells,
                ])
            }
        }

        try readme(siteLocations: siteLocations, heldOut: heldOut)
            .write(to: output.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try answers(heldOut: heldOut)
            .write(to: output.appendingPathComponent("answers.md"), atomically: true, encoding: .utf8)

        let hashes = try packetFiles(in: output).map { path in
            (path: path, sha256: try sha256(of: output.appendingPathComponent(path)))
        }
        try (hashes.map { "\($0.sha256)  \($0.path)" }.joined(separator: "\n") + "\n")
            .write(to: output.appendingPathComponent("SHA256SUMS"), atomically: true, encoding: .utf8)

        let keyObject: [String: Any] = [
            "task": "ASKI-111",
            "created": ISO8601DateFormatter().string(from: createdAt),
            "control": "FrozenRenderReference",
            "treatment": "NearWhiteTaper, the ASKI-108 pre-registered arm",
            "sites": keySites,
            "heldOut": keyHeldOut,
            "packetSHA256": Dictionary(uniqueKeysWithValues: hashes.map { ($0.path, $0.sha256) }),
        ]
        let keyData = try JSONSerialization.data(withJSONObject: keyObject, options: [.prettyPrinted, .sortedKeys])
        try fileManager.createDirectory(at: key.deletingLastPathComponent(), withIntermediateDirectories: true)
        try keyData.write(to: key, options: .withoutOverwriting)

        return Summary(
            heldOut: heldOut, portraitInvariants: portraitInvariants,
            heldOutInvariantFailures: heldOutFailures, packetFiles: hashes,
            keySHA256: SHA256.hash(data: keyData).map { String(format: "%02x", $0) }.joined())
    }

    /// The pixel rectangle of a block of cells, at `xScale × yScale` pixels per cell.
    static func cellRect(
        rows: ClosedRange<Int>, columns: ClosedRange<Int>, xScale: Double, yScale: Double,
        width: Int, height: Int
    ) -> CGRect {
        let x0 = Int((Double(columns.lowerBound) * xScale).rounded(.down))
        let x1 = min(width, Int((Double(columns.upperBound + 1) * xScale).rounded(.down)))
        let y0 = Int((Double(rows.lowerBound) * yScale).rounded(.down))
        let y1 = min(height, Int((Double(rows.upperBound + 1) * yScale).rounded(.down)))
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private static func writeCrop(_ image: CGImage, _ rect: CGRect, to url: URL) throws {
        guard let crop = image.cropping(to: rect) else {
            throw PacketError(message: "cannot crop \(rect) from a \(image.width)x\(image.height) image")
        }
        try DemoImageIO.writePNG(crop, to: url.path)
    }

    private static func packetFiles(in directory: URL) throws -> [String] {
        guard let enumerator = FileManager.default.enumerator(atPath: directory.path) else { return [] }
        var files: [String] = []
        for case let path as String in enumerator {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(path).path, isDirectory: &isDirectory)
            if !isDirectory.boolValue { files.append(path) }
        }
        return files.sorted()
    }

    private static func sha256(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    static func readme(siteLocations: [String], heldOut: [String]) -> String {
        """
        # ASKI-111 blinded review packet

        Do not open the key file. It sits outside this folder, and the lead keeps it
        until your answers are recorded. Do not run the lab command that built this
        packet, and do not compare these files with any other render of the same
        images.

        Every folder holds two renders of the same source, labeled A and B. In each
        folder the labels were assigned at random and independently. One side is the
        frozen reference render and the other is an experimental change to it. Judge
        only what you see. View every image at its native pixel size (100%, no
        scaling). Do not enhance contrast and do not zoom past 100%. Record each
        answer in `answers.md` before moving to the next item, and do not revise
        an answer after seeing a later item.

        ## Part 1: four portrait sky sites

        `sites/site-1` to `sites/site-4` each hold `A.png` and `B.png`,
        native-resolution crops of two renders of the James Lovell portrait, and
        `source.png`, the matching neighborhood of the source photograph. At each
        site, a smooth part of the sky meets a run of glyphs. The site is the
        transition from the cell left of the named boundary to the cell right of it.

        \(siteLocations.map { "- " + $0 }.joined(separator: "\n"))

        For each site, choose the side whose transition at the named boundary is
        less abrupt: A, B, or tie. Choose tie if you cannot tell.

        ## Part 2: 21 held-out fixtures

        `held-out/<asset>/` holds `A.png` and `B.png`, full native renders,
        and `source.jpg`, the source image. For each fixture, compare A with B and
        answer:

        1. Does either side lose subject or line legibility that the other side keeps?
           Answer none, A, or B, and say where.
        2. Does either side show a distracting halo (a visible fringe or band around
           subjects or lines that the other side does not show)? Answer none, A, or B,
           and say where.

        Fixtures: \(heldOut.joined(separator: ", ")).

        ## Integrity

        `SHA256SUMS` lists every file in this folder except itself. The key records
        the same hashes.

        """
    }

    static func answers(heldOut: [String]) -> String {
        var text = "# ASKI-111 review answers\n\nReviewer:\nDate (UTC):\nDisplay used:\n\n"
        text += "## Part 1: portrait sky sites\n\n"
        text += "| Site | Less abrupt transition (A / B / tie) | Notes |\n| --- | --- | --- |\n"
        for number in 1...4 { text += "| \(number) |  |  |\n" }
        text += "\n## Part 2: held-out fixtures\n\n"
        text += "| Fixture | Legibility loss (none / A / B) | Distracting halo (none / A / B) | Where / notes |\n"
        text += "| --- | --- | --- | --- |\n"
        for asset in heldOut { text += "| \(asset) |  |  |  |\n" }
        return text
    }
}
