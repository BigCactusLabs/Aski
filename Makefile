.PHONY: test-infra check check-fast format-check test test-without-video-deadlock test-video-deadlock test-fast test-snapshots test-media test-research test-artifacts docc docs-check research-check lifecycle-check bench regen-kernels regen-vectors audit-vectors regen-repo-map repo-map-check doctor release-preflight package-cli

check:
	just check

check-fast:
	just check-fast

format-check:
	just format-check

test:
	just test

test-without-video-deadlock:
	just test-without-video-deadlock

test-video-deadlock:
	just test-video-deadlock

test-fast:
	just test-fast

test-snapshots:
	just test-snapshots

test-media:
	just test-media

test-research:
	just test-research

test-artifacts:
	just test-artifacts

docc:
	just docc

docs-check:
	just docs-check

research-check:
	just research-check

lifecycle-check:
	just lifecycle-check

bench:
	just bench

regen-kernels:
	just regen-kernels

regen-vectors:
	just regen-vectors

audit-vectors:
	just audit-vectors

regen-repo-map:
	just regen-repo-map

repo-map-check:
	just repo-map-check

doctor:
	just doctor

release-preflight:
	just release-preflight

package-cli: export ASKI_PACKAGE_DESTINATION := $(value ASKI_PACKAGE_OUTPUT)
package-cli: export ASKI_PACKAGE_RELEASE := $(value ASKI_PACKAGE_VERSION)
package-cli:
	just package-cli "$${ASKI_PACKAGE_DESTINATION:?Set ASKI_PACKAGE_OUTPUT to a new output directory}" "$$ASKI_PACKAGE_RELEASE"

test-infra:
	just test-infra
