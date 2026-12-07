import CoreGraphics
import CoreImage
import CoreText
import Foundation

internal struct CellRaster: Sendable {
    let image: CIImage
    let pixelWidth: Int
    let pixelHeight: Int
}

internal enum CellCoverageMode: Sendable {
    case multiplyCoverage
    case intrinsicAlpha
}

internal enum CellRasterBuilder {
    static func makeASCIIRaster(
        grid: ASCIIGrid,
        font: ASCIIFont,
        scale: CGFloat,
        coverageMode: CellCoverageMode = .multiplyCoverage
    ) -> CellRaster {
        return autoreleasepool {
            guard scale > 0, scale.isFinite else {
                return emptyRaster()
            }

            let glyphWidth = font.pointSize * 0.6
            let glyphHeight = font.pointSize * 1.2
            guard
                let pixelWidth = RenderPixelBounds.pixelExtent(CGFloat(grid.columns) * glyphWidth * scale),
                let pixelHeight = RenderPixelBounds.pixelExtent(CGFloat(grid.rows) * glyphHeight * scale)
            else {
                return emptyRaster()
            }
            guard pixelWidth > 0, pixelHeight > 0 else {
                return emptyRaster()
            }

            let cgColorSpace = grid.composition.cgColorSpace(for: grid.colorSpace)

            guard
                let context = CGContext(
                    data: nil,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: pixelWidth * 4,
                    space: cgColorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return emptyRaster()
            }

            context.scaleBy(x: scale, y: scale)
            context.clear(
                CGRect(
                    x: 0,
                    y: 0,
                    width: CGFloat(pixelWidth) / scale,
                    height: CGFloat(pixelHeight) / scale
                ))
            context.textMatrix = .identity

            var lineCache = CellLineCache(font: font)
            let baselineOffset = CTFontGetDescent(font.ctFont)

            RasterDrawLock.withLock {
                func effectiveAlpha(_ cell: ASCIICell) -> Float {
                    let rawAlpha =
                        switch coverageMode {
                        case .multiplyCoverage: cell.alpha * cell.coverage
                        case .intrinsicAlpha: cell.alpha
                        }
                    return max(0, min(1, rawAlpha))
                }
                func drawGlyph(_ cell: ASCIICell, _ foregroundColor: CGColor, rowIndex: Int, columnIndex: Int, y: CGFloat) {
                    let codepoint = cell.character.unicodeScalars.first?.value ?? 0
                    if (0x2800...0x28FF).contains(codepoint) {
                        let cellRect = CGRect(
                            x: CGFloat(columnIndex) * glyphWidth,
                            y: CGFloat(grid.rows - rowIndex - 1) * glyphHeight,
                            width: glyphWidth,
                            height: glyphHeight
                        )
                        BrailleRasterizer.draw(
                            codepoint: codepoint,
                            foregroundColor: foregroundColor,
                            in: context,
                            rect: cellRect
                        )
                    } else {
                        let line = lineCache.line(for: cell.character)
                        context.setFillColor(foregroundColor)
                        context.textPosition = CGPoint(x: CGFloat(columnIndex) * glyphWidth, y: y)
                        CTLineDraw(line, context)
                    }
                }

                // Per-cell grounds (ASKI-107 research SPI): read once; same fill
                // and clip as ImageRenderer.drawCells. Without a table the loop
                // draws glyphs only.
                if let grounds = grid.cellGrounds {
                    for (rowIndex, row) in grid.cells.enumerated() {
                        let y = CGFloat(grid.rows - rowIndex - 1) * glyphHeight + baselineOffset
                        for (columnIndex, cell) in row.enumerated() {
                            let alpha = effectiveAlpha(cell)
                            guard alpha > 0 else { continue }
                            let foregroundColor = grid.colorSpace.encodedColor(cell.displayColor, alpha: alpha)
                            let rect = CellGroundGeometry.snappedCellRect(
                                in: context,
                                column: columnIndex,
                                rowFromBottom: grid.rows - rowIndex - 1,
                                glyphWidth: glyphWidth,
                                glyphHeight: glyphHeight
                            )
                            context.setFillColor(
                                grid.colorSpace.encodedColor(grounds[rowIndex][columnIndex], alpha: alpha))
                            context.fill(rect)
                            context.saveGState()
                            context.clip(to: rect)
                            drawGlyph(cell, foregroundColor, rowIndex: rowIndex, columnIndex: columnIndex, y: y)
                            context.restoreGState()
                        }
                    }
                } else {
                    for (rowIndex, row) in grid.cells.enumerated() {
                        let y = CGFloat(grid.rows - rowIndex - 1) * glyphHeight + baselineOffset
                        for (columnIndex, cell) in row.enumerated() {
                            let alpha = effectiveAlpha(cell)
                            guard alpha > 0 else { continue }
                            let foregroundColor = grid.colorSpace.encodedColor(cell.displayColor, alpha: alpha)
                            drawGlyph(cell, foregroundColor, rowIndex: rowIndex, columnIndex: columnIndex, y: y)
                        }
                    }
                }
            }

            guard let cgImage = context.makeImage() else {
                return emptyRaster()
            }
            return CellRaster(image: CIImage(cgImage: cgImage), pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        }
    }

    private static func emptyRaster() -> CellRaster {
        CellRaster(image: CIImage(color: .clear).cropped(to: .zero), pixelWidth: 0, pixelHeight: 0)
    }
}

extension CellRasterBuilder {
    static func makeTileRaster(
        grid: TileGrid,
        mode: TileGridMode,
        cellShape: TileCellShape,
        scale: CGFloat,
        coverageMode: CellCoverageMode = .multiplyCoverage
    ) -> CellRaster {
        return autoreleasepool {
            guard scale > 0, scale.isFinite, !grid.cells.isEmpty, grid.columns > 0, grid.rows > 0 else {
                return emptyRaster()
            }

            var maxX: CGFloat = 0
            var maxY: CGFloat = 0
            for (rowIndex, row) in grid.cells.enumerated() {
                guard !row.isEmpty else { continue }
                let bounds = cellBounds(
                    column: row.count - 1,
                    row: rowIndex,
                    shape: cellShape,
                    scale: scale
                )
                maxX = max(maxX, bounds.maxX)
                maxY = max(maxY, bounds.maxY)
            }

            guard
                let pixelWidth = RenderPixelBounds.pixelExtent(maxX),
                let pixelHeight = RenderPixelBounds.pixelExtent(maxY)
            else {
                return emptyRaster()
            }
            guard pixelWidth > 0, pixelHeight > 0 else {
                return emptyRaster()
            }

            guard
                let context = CGContext(
                    data: nil,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: pixelWidth * 4,
                    space: grid.cgColorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else {
                return emptyRaster()
            }

            context.translateBy(x: 0, y: CGFloat(pixelHeight))
            context.scaleBy(x: 1, y: -1)
            context.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

            grid.renderCellsForRaster(
                mode: mode,
                cellShape: cellShape,
                scale: scale,
                coverageMode: coverageMode,
                in: context
            )

            guard let cgImage = context.makeImage() else {
                return emptyRaster()
            }
            return CellRaster(image: CIImage(cgImage: cgImage), pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        }
    }
}
