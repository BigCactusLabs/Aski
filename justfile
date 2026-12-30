set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

default:
    @just --list

check:
    ./Scripts/swift-format-check.sh
    xcrun swift build --build-tests
    just docs-check
    just backlog-check
    ASKI_SKIP_BUILD=1 just lifecycle-check
    ASKI_SKIP_BUILD=1 just repo-map-check
    ASKI_SKIP_BUILD=1 ASKI_SKIP_REGISTRY_TESTS=1 ASKI_SKIP_MEDIA_TESTS=1 just test-without-video-deadlock
    ASKI_SKIP_BUILD=1 ASKI_SERIAL_MEDIA=1 just test-media
    ASKI_SKIP_BUILD=1 just test-video-deadlock
    ./Scripts/validate-docc.sh

# Fast inner-loop gate: format + filtered tests + structural checks.
# Skips the full executable build, the full `swift test` suite, and DocC.
# Run `just check` before committing.
check-fast:
    ./Scripts/swift-format-check.sh
    just test-fast
    just docs-check
    just backlog-check
    ASKI_SKIP_BUILD=1 just lifecycle-check
    ASKI_SKIP_BUILD=1 just repo-map-check

format-check *args:
    ./Scripts/swift-format-check.sh {{ args }}

test:
    xcrun swift test

test-without-video-deadlock:
    if [[ -n "${ASKI_SKIP_BUILD:-}" && -n "${ASKI_SKIP_REGISTRY_TESTS:-}" && -n "${ASKI_SKIP_MEDIA_TESTS:-}" ]]; then xcrun swift test --skip-build --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock|everyNoteHasValidFrontMatter|generatedArtifactsAreInSync|everyCorpusAndResultHasValidManifest|generatedMapIsInSync|GIF|Video|MotionLab'; elif [[ -n "${ASKI_SKIP_BUILD:-}" && -n "${ASKI_SKIP_REGISTRY_TESTS:-}" ]]; then xcrun swift test --skip-build --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock|everyNoteHasValidFrontMatter|generatedArtifactsAreInSync|everyCorpusAndResultHasValidManifest|generatedMapIsInSync'; elif [[ -n "${ASKI_SKIP_BUILD:-}" ]]; then xcrun swift test --skip-build --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; else xcrun swift test --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; fi

test-video-deadlock:
    if [[ -n "${ASKI_SKIP_BUILD:-}" ]]; then xcrun swift test --skip-build --no-parallel --filter 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; else xcrun swift test --no-parallel --filter 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; fi

test-fast:
    xcrun swift test --skip 'Snapshot|GIF|Video|MotionLab|AccessLab|DecolorLab|ColorLab|Research|RepoMap|DocumentationLinkTests|CommandSurfaceTests|CommandSurfaceGoldenTests|KnobDocumentationTests|Metallib|Artifact'

test-snapshots:
    xcrun swift test --filter 'SnapshotTests|BuiltInPaletteSnapshotTests|MaskSnapshotTests|TileGridRenderingSnapshotTests|CompositionSnapshotTests|EffectKernelSnapshotTests'

test-media:
    if [[ -n "${ASKI_SERIAL_MEDIA:-}" && -n "${ASKI_SKIP_BUILD:-}" ]]; then xcrun swift test --skip-build --no-parallel --filter 'GIF|Video|MotionLab' --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; elif [[ -n "${ASKI_SERIAL_MEDIA:-}" ]]; then xcrun swift test --no-parallel --filter 'GIF|Video|MotionLab' --skip 'encoderCompletesWithSpacedAppendsAtScale|convertVideoChainCompletesAtScaleWithoutDeadlock'; else xcrun swift test --filter 'AskiGIF|AskiVideo|AskiMotionLab|AskiResampleGIF|AskiResampleVideo|GIF89aFixture'; fi

test-research:
    xcrun swift test --filter 'Research|Manifest|AskiColorLab|AskiAccessLab|AskiDecolorLab|AskiMotionLab'

test-artifacts:
    xcrun swift test --filter 'CommandSurfaceTests|CommandSurfaceGoldenTests|KnobDocumentationTests|DocumentationLinkTests|ResearchRegistryTests|ResearchManifestTests|RepoMapRegistryTests|MetallibArtifactTests|MetallibFallbackTests'

docc:
    ./Scripts/validate-docc.sh

# Offline navigation guard; no Swift build or Apple tools required.
docs-check:
    python3 -B Scripts/check-doc-links.py

# Offline Backlog.md guard: whole task graph (duplicate IDs across tasks/, completed/
# and archive/tasks/, self-dependencies, cycles, dangling or archived-unfinished
# dependencies) plus the Done-regression check against ASKI_BACKLOG_BASE
# (default origin/main) when that ref exists. See docs/agents/backlog.md.
backlog-check:
    @base="${ASKI_BACKLOG_BASE:-origin/main}"; if git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then python3 -B Scripts/check-backlog.py --base "$base"; else echo "backlog-check: base $base not found; graph check only"; python3 -B Scripts/check-backlog.py; fi

research-check:
    just lifecycle-check

lifecycle-check:
    if [[ -n "${ASKI_SKIP_BUILD:-}" ]]; then xcrun swift run --skip-build BuildResearchIndex --check; else xcrun swift run BuildResearchIndex --check; fi

# Validate complete evidence, not just the plugin exit code. See docs/benchmark-validation.md.
[positional-arguments]
bench *args:
    python3 -B Scripts/validate-benchmarks.py "$@"

regen-kernels:
    xcrun swift run BuildKernelLibrary

regen-vectors:
    xcrun swift run BuildStandardVectors

audit-vectors *args:
    xcrun swift run BuildStandardVectors --audit {{ args }}

regen-repo-map:
    xcrun swift run BuildRepoMap

repo-map-check:
    if [[ -n "${ASKI_SKIP_BUILD:-}" ]]; then xcrun swift run --skip-build BuildRepoMap --check; else xcrun swift run BuildRepoMap --check; fi

doctor *args:
    ./Scripts/repo-doctor.sh {{ args }}

release-preflight *args:
    ./Scripts/repo-doctor.sh {{ args }}

# Build a relocatable CLI candidate; output_dir must not already exist.
# An optional release_version (X.Y.Z) names the archive and requires tag vX.Y.Z at HEAD.
# Export the arguments so they are not interpolated as shell code.
# [no-cd]: a relative output_dir resolves against the invoking directory.
[no-cd]
package-cli $output_dir $release_version="":
    "{{ justfile_directory() }}/Scripts/package-cli.sh" --output-dir "$output_dir" ${release_version:+--version "$release_version"}

# Portable script regression tests (Python 3 standard library; fake Apple tools).
# Separate from the unchanged, macOS-only acceptance gate.
test-infra:
    python3 -B -m unittest discover -s Scripts/tests -p 'test_*.py' -v
