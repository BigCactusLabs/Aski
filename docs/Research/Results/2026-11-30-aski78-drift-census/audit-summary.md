# Core Text vector drift audit

- Disposition: **TRIGGERED**
- Tolerance: `0.00100000005` (strictly greater fires)
- Maximum observed component delta: `0.0451757461`
- Brightness sort permutation changed: **yes**
- Byte-identical sets: 1 of 10
- Sets with byte drift: standard, minimal, blocks, dots, lines, diagonal, cross, diamond, mixed

The audit generated every selected v3 binary in memory. It did not write to `Sources/Aski/Resources/ShapeData/`.
A trigger fires if any recorded component delta is greater than `0.001` or if the brightness-sorted scalar order changes.
A snapshot or selection-golden change during an authorized regeneration is a separate trigger.

## Toolchain provenance

- Aski commit: `11d3f401c7cb97c8c45f29a140e92b733d90bcf0`
- macOS: `Version 27.2.1 (Build 26B8132)`
- Xcode: `Xcode 27.2; Build version 27B52`
- Swift: `swift-driver version: 1.168.6 Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1); Target: arm64-apple-macosx27.2.0`
- Command: `BuildStandardVectors --audit --output-dir <scratch>/audit-debug`

## Files

- `set-summary.csv`: per-set byte identity, maximum delta, and order result.
- `glyph-drift.csv`: per-glyph deltas for all stored v3 channels.
