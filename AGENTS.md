# git-diff-parser — contributor & agent guide

Conventions for working in this repository. Written for humans and coding
agents alike; nothing here is specific to any particular tool or model.

## What this is

A Swift library that parses unified git diffs into the files and lines they
touch. One product, `GitDiffKit`. Tooling built on top of it (build/lint
log parsing, PR diagnostics, the CLI) lives in
[swift-steward](https://github.com/marosoaie/swift-steward) — keep it out of
this repository.

The package takes **no dependencies**, and that is part of what it offers;
adding one needs the maintainer's explicit agreement. `Sources/` doesn't
import Foundation either, so the library builds on every Apple platform and
on Linux; only the tests may use it, guarding Darwin-only APIs with
`#if canImport(Darwin)`. `ByteLineConsumer`
(chunk-to-line splitting) is internal.

The one exception to both rules, agreed by the maintainer on 2026-10-27, is
`Dangerfile/`: this repository's own pull request checks, a separate
package that depends on swift-steward, steward-lang-swift and swift-syntax
and runs in CI through
[steward-action](https://github.com/marosoaie/steward-action). It never
reaches the library's users: GitDiffKit's `Package.swift` doesn't name it,
and SwiftPM reads only the manifests of the packages a graph declares, so
a nested package's dependencies are never resolved, fetched, or built for
anyone who depends on GitDiffKit. Keep it that way: nothing in the root
manifest refers to `Dangerfile/`.

## Commands

```sh
swift build                        # must complete with zero warnings
swift test                        # full suite (~10 s warm)
GIT_DIFF_PARSER_SKIP_NETWORK_TESTS=1 swift test   # offline subset
xcodebuild test -scheme git-diff-parser -destination platform=macOS
swift build -c release            # for benchmarks — never benchmark debug builds
scripts/style                     # formatting and strict lint must pass
swift test --package-path Dangerfile   # the PR checks' rules
```

Run `scripts/style` on macOS before committing and in CI. Use `scripts/style fix` to
apply formatting and check lint. Run `scripts/test-style` to verify the rules.
Use SwiftFormat 0.64.8 and SwiftLint 0.65.1. On macOS, install the pinned
binaries locally with `scripts/install-style-tools`
and prepend the printed directory to PATH. Upgrade the installer, version
checks and configuration together. Keep formatting separate from logic changes.
Formatting failures appear in the job log. Steward reads SwiftLint diagnostics.

Use four spaces and at most 200 columns. Wrap lists before the first item,
one per line with trailing commas and balanced closing delimiters. Group
imports alphabetically by access with testable imports last. Put stored
property attributes on the preceding line. Keep short guards inline and
align multiline guard conditions below the keyword with `else` on its own
line. Keep `} else {` together. Preserve test names and multiline string values.

Give each non-private top-level type its own `Type.swift`. Keep nested
types with their owner and standalone extensions in `Type+Purpose.swift`.
Keep private and fileprivate helpers beside their consumers. Never widen
access to split a file. Explain narrow lint exceptions at the declaration.
Keep generated files and third-party fixtures out of formatting.

Review higher-order closures in sources and tests for writes to captured
locals, properties, globals and referenced objects, including indirect
writes. Never mutate external state in these closures. Prefer transformations
or an explicit `reduce(into:)` accumulator. Preserve order and streaming.
Use a documented loop for stateful processing instead of disguising it
with `forEach`. Review this manually because lint cannot prove purity.

CI writes both logs in a fresh directory under `RUNNER_TEMP`. For a local
run, write fresh `build.log` and `swiftlint.log` in the checkout root or
set `STEWARD_LOG_DIR` to an absolute directory and write both files there.
Before publishing, run `swift run --package-path Dangerfile Dangerfile --base origin/main`
on the committed head. Inspect warnings even when the command succeeds.

Real-world test fixtures resolve from
`~/Library/Caches/git-diff-parser-tests/` (on Linux,
`${XDG_CACHE_HOME:-~/.cache}/git-diff-parser-tests/`), then the network.
CI runs the full suite on macOS and on Ubuntu (`swift:6.2` image).

## Coding style

**Functional over imperative.** Prefer `map` / `filter` / `compactMap` /
`reduce` / `flatMap` / `contains(where:)` over `for` and `while`
loops wherever practical. An imperative loop is the exception and needs to
earn its place: a measured hot path (byte-level scanning, binary search), a
stateful cursor that combinators would obscure, or a mid-scan feedback
condition that isn't a clean fold. When you keep one, say why in a comment.
When output size is unbounded, stream through a loop or `.lazy` rather
than materializing intermediate arrays.

**Value types only.** Structs and enums; no classes. Caseless enums as
namespaces. Composition over inheritance: inject behavior as `@Sendable`
closures rather than subclassing.

**Swift API Design Guidelines** for all public API: argument labels that
read as prose (`contains(line:in:tolerance:)`), initializers for conversions
(`ChangedLineNumbers(diff:)`), `consume(...)`/`finalize()` for streaming builders.
Every public symbol carries a doc comment that starts with a one-sentence
summary; document behavioral quirks (normalization, performance caveats) at
the declaration. Public model types get explicit public memberwise
initializers. Encoded key names are wire contracts — decouple them from
Swift property names with `CodingKeys` instead of renaming properties.
In a name, "lines" means lines of text: one span of line numbers is a
`lineRange`, a set, list or per-file map of them is `…LineNumbers`
(`ChangedLineNumbers`, `allLineNumbers`), and one number stays `line` or
`lineNumber`.

**Strict concurrency and memory safety.** The package enables
`ExistentialAny`, `MemberImportVisibility`, `InferIsolatedConformances`,
`NonisolatedNonsendingByDefault`, and `strictMemorySafety()` on every
target. Keep the build warning-free — a warning is a defect. Mark value
types `Sendable`; a type that can't be (e.g. it stores a `Regex`) stays
deliberately non-Sendable rather than lying.

**Never trap on untrusted input.** Diffs are hostile input: overflow-check
arithmetic at parse boundaries (`multipliedReportingOverflow`), never
subscript a `split` result without `omittingEmptySubsequences: false`, order
comparisons so extreme values can't overflow, no force unwraps outside
tests. The library does not throw on malformed input — it degrades locally
(skips the damaged file, keeps parsing). Only the test support throws
(`FixtureError`, with a remediation hint).

**Streaming invariants.** Hot paths parse bytes (`ArraySlice<UInt8>`);
`String` and `Regex` are only reached after a cheap byte-level gate. Results
must be byte-for-byte identical for any input chunking (tested down to
1-byte chunks). On Darwin, wrap `FileHandle.read` loops in
`autoreleasepool` — without it the autoreleased chunks accumulate and
streaming silently degrades to whole-file memory. Store line sets as merged ranges (`LineRangeSet`), never
per-line collections.

**Multiline string literals over `+`-concatenated literals** — for any
multi-part string (fixtures, messages), use `"""` with `\`
line-continuations and interpolation. Significant trailing whitespace inside
a literal is spelled `\u{20}` so editors and linters can't eat it.

**Doc comments on public API; elsewhere only where names fall short.**
Public symbols always get the doc comment described above. Non-public
declarations (methods, types, properties, and the like) get a doc comment
only when their names and, for methods, parameter labels don't make the
behavior clear. Beyond the required public summary, keep every comment to
the point and explain why, not what — constraints, traps, and
justifications (e.g. why a loop stays imperative, why a pool per read
iteration), never narration of the next line.

## Testing

- swift-testing (`@Suite`/`@Test`) with sentence-style names
  ("a diff truncated mid-hunk neither invents lines nor loses the next
  file"); parameterized tests via `arguments:`; traits for `.serialized`,
  `.timeLimit`, `.enabled(if:)`.
- Keep test arguments short; build big inputs inside the test from a
  small enum or count. swift-testing prints every argument in full, and
  GitHub's runner stalls on a megabyte-long log line, which hangs the
  whole run.
- Validate against **oracles**, not hand-computed expectations, where one
  exists: per-file changed-line counts are cross-checked against
  `git apply --numstat` on real diffs (Linux kernel, redis,
  swift-argument-parser).
- Every bug fix lands with a regression test (see `MalformedInputTests`).
- Hostile input is tested by seeded mutations of the real fixtures and a
  corpus (`MutationTests`): byte noise and structural edits must never
  trap, must not change results across chunkings, and must leave the
  files they didn't touch exactly as parsed clean; an input that still
  parses without damage must render back to the same model. CI runs a few hundred
  seeds; a failure names its seed, and `GIT_DIFF_PARSER_MUTATION_SEEDS`
  (one seed, or a quoted range such as `'0..<100000'`) reruns it.
  Linux CI also fuzzes for a minute with libFuzzer
  (`Fuzz/FuzzTarget.swift` says how to run it).
- Performance-relevant changes are benchmarked on the kernel-diff fixtures
  in release mode before merging; parsing throughput (~0.2 s / 70 MB) and
  flat peak memory are the budget.
- Tests must pass under both `swift test` and Xcode/`xcodebuild test` — the
  runners lay out build products and resource bundles differently.

## Git

- Commit subjects in imperative mood; bodies explain the why and any
  verification performed.
- `main` is PR-only; the maintainer reviews and merges.
- Never commit large binaries, and no Git LFS: SwiftPM consumers clone this
  repo, and LFS breaks checkouts on machines with missing or misconfigured
  `git-lfs`. Big test fixtures are downloaded and cached at test time
  instead.
- Material from another project (a fixture, say) is committed with its
  licence next to it and an entry in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Releases are semver git tags — no binaries. 0.x releases may break API;
  from 1.0 on, semver applies strictly. The maintainer drives version
  numbers and releases; never tag or release unprompted.
- A release is made by the Release workflow
  (`.github/workflows/release.yml`), run by hand from `main` with the
  version, `MAJOR.MINOR.PATCH` without the `v`, and optional notes, which
  GitHub generates when none are given:
  `gh workflow run release.yml --ref main -f version=0.4.0 -F notes=@notes.md`.
  It refuses a version that's already tagged, or isn't greater than every
  version tagged so far, with or without the `v`
  (`.github/scripts/check-release-version.sh`); runs the tests, with a
  read-only token; and then, in a job of its own that builds nothing and
  alone can write (`contents: write`), tags the commit `vX.Y.Z`, publishes
  the release, and checks that the tag is the tested commit. Tags are
  `vX.Y.Z` from 0.4.0 on; the tags up to `0.3.0` have no `v`
  and stay as they are, since SwiftPM reads both forms. A release the
  workflow publishes is immutable: its tag can't be moved, nor deleted
  while the release exists, and its name can't be used again; its title
  and notes can still be edited.
