# Validating GitDiffKit

## Every commit of local clones

[Run the local sweep](../INTERNALS.md#every-commit-of-local-clones)
to compare per-file counts with Git and check byte-for-byte rendering.
The recipe includes the nine pinned revisions and explains the treatment
of type changes and binary files.

## Real pull requests against GitHub

[Run the GitHub comparison](../INTERNALS.md#real-pull-requests-against-github)
for a separate check against the REST API, subject to its size limits.

## Platforms in CI

See the [build matrix](../.github/workflows/ci.yml) and
[package requirements](../README.md).

## Platforms tried once

The library built with Swift 6.2.4 for Windows, WASI and static Linux.
On Windows, 158 tests passed and 25 failed in test support and path
handling. The WASI SDK lacked Foundation APIs used by the tests and
the static Linux SDK lacked swift-testing. Neither built the test suite.

## A cold read

Start with the [examples](../README.md). For byte paths, line limits
and unsupported formats see the [diff model](diff-model.md).
