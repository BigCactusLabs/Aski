import ArgumentParser
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AskiCLI
@testable import AskiToolSupport

/// ASKI-107: `aski render --cell-color-fit`.
@Suite struct CellColorFitCLITests {
    @Test func fitIsOffByDefaultAndParsesBothModes() throws {
        let plain = try AskiRenderCommand.parse(["input.jpg"])
        #expect(plain.arguments.cellColorFit == nil)
        #expect(plain.arguments.resolvedCellColorFit == nil)

        let perCell = try AskiRenderCommand.parse(["input.jpg", "--cell-color-fit", "per-cell"])
        #expect(perCell.arguments.cellColorFit == .perCell)
        let fit = try #require(perCell.arguments.resolvedCellColorFit)
        guard case .perCell = fit.ground else {
            Issue.record("per-cell parsed as \(fit.ground)")
            return
        }
        #expect(fit.preserveSourceAspect)

        let flat = try AskiRenderCommand.parse([
            "input.jpg", "--cell-color-fit", "flat", "--background", "#204060", "--no-preserve-aspect",
        ])
        let flatFit = try #require(flat.arguments.resolvedCellColorFit)
        guard case .flat(let color) = flatFit.ground else {
            Issue.record("flat parsed as \(flatFit.ground)")
            return
        }
        #expect(color == flat.arguments.background.cgColor)
        #expect(flatFit.preserveSourceAspect == false)

        #expect(throws: (any Error).self) {
            try AskiRenderCommand.parse(["input.jpg", "--cell-color-fit", "unknown"])
        }
    }

    @Test func flatFitRequiresAnOpaqueBackground() {
        do {
            _ = try AskiRenderCommand.parse(["input.jpg", "--cell-color-fit", "flat", "--background", "clear"])
            Issue.record("flat fit on a clear background parsed without error")
        } catch {
            #expect(AskiRenderCommand.exitCode(for: error).rawValue == DemoExitCode.usage.rawValue)
            #expect(String(describing: error).contains("--cell-color-fit flat requires an opaque --background"))
        }
    }

    @Test func perCellFitRendersAndChangesTheImage() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aski-107-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let input = directory.appendingPathComponent("ramp.png")
        try Self.writeRamp(to: input)
        func render(_ extra: [String], to name: String) throws -> Data {
            let output = directory.appendingPathComponent(name)
            let arguments = try RenderArguments.parse(
                [
                    input.path, "--columns", "20", "--render-png", output.path, "--width", "200",
                    "--output", directory.appendingPathComponent(name + ".txt").path,
                ] + extra)
            #expect(arguments.execute() == .success)
            return try Data(contentsOf: output)
        }
        let plain = try render([], to: "plain.png")
        let fitted = try render(["--cell-color-fit", "per-cell"], to: "fit.png")
        #expect(plain != fitted)
        let plainText = try String(contentsOf: directory.appendingPathComponent("plain.png.txt"), encoding: .utf8)
        let fittedText = try String(contentsOf: directory.appendingPathComponent("fit.png.txt"), encoding: .utf8)
        #expect(plainText == fittedText)
    }

    static func writeRamp(to url: URL) throws {
        let width = 160
        let height = 120
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<width {
            context.setFillColor(
                CGColor(srgbRed: CGFloat(x) / CGFloat(width), green: 0.4, blue: 1 - CGFloat(x) / CGFloat(width), alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
