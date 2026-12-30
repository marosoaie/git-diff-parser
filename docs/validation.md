# Validating GitDiffKit

## At a glance

All 137,159 commits across nine repositories matched Git after accounting
for type changes and content-free binary files. All 106 pull requests across 23
repositories matched GitHub's per-file counts. See the [case list](../Tests/GitDiffKitTests/GitHubPullRequests.swift).

## Environment

The October 2026 comparisons ran on macOS 26.6.2 with Swift 6.4 and
Git 2.54.0. These figures describe a sample, not a guarantee for all diffs.

## Every commit of local clones

[Run the local sweep](../INTERNALS.md#every-commit-of-local-clones)
to compare per-file counts with Git and check byte-for-byte rendering.
The recipe includes the nine pinned revisions and explains the treatment
of type changes and content-free binary files.

## Real pull requests against GitHub

[Run the GitHub comparison](../INTERNALS.md#real-pull-requests-against-github)
for a separate check against the REST API, subject to its size limits.

## Git settings that change the diff

A separate check compared GitDiffKit's counts with `git diff --numstat`
over `ce8bbbf..8f46c19` in this repository. The counts matched Git
with mnemonic prefixes, histogram diffs, copy
detection, `--relative=Sources` and `diff.noprefix`. With `--relative=Sources`,
paths are relative to `Sources`. The sample kept the first directory
with `diff.noprefix`. See the [prefix heuristic](../Sources/GitDiffKit/FileHeaderParser.swift)
for ambiguous prefix letters. `GitApplyOracleTests` covers prefix,
histogram and copy-detection variants. The tree comparison expects
repository-relative paths, so the `--relative` case was checked separately.

### A1: coloured diffs

The parser strips Git's colour escapes and renders plain text, so
coloured input does not round-trip byte for byte. `GitApplyOracleTests` exercises
`--color=always`. Prefer `--no-color` when producing a diff for a tool.

## Platforms in CI

See the [build matrix](../.github/workflows/ci.yml) and
[package requirements](../README.md).

## Platforms tried once

Tests passed on macOS with Swift 6.2.0 and on RHEL 9 with `diffutils`
installed for the plain diff test. The library built with Swift 6.2.4 for Windows, WASI and static Linux.
On Windows the tests built and 158 passed. All 25 failures were in
test support (invoking commands through `/usr/bin/env`) and the
documentation check (assuming `/` separators).
The WASI SDK lacked Foundation APIs used by the tests and
the static Linux SDK lacked swift-testing. Neither built the test suite.

## A cold read

A new Linux package read three real diffs using the README. Start with the [examples](../README.md). For byte paths, line limits
and unsupported formats see the [diff model](diff-model.md).

## Findings

Ubuntu 22.04 catches accidental use of `memmem` in test support on older
glibc. The Darwin sweep exercises the subprocess autorelease pool that
prevents `EBADF`. The fuzz recipe expects objects under `release/`.
SwiftPM 6.4 uses `out/`, so its CI job does not run that recipe.
