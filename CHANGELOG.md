# Changelog

Every notable change to GitDiffKit. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions
follow [semantic versioning](https://semver.org/spec/v2.0.0.html): until
1.0, a minor version may break the API.

## 0.4.1 — 2027-01-02

A release of fixes: the API is 0.4.0's. GitDiffKit now finds the same
files as `git apply` in more damaged and mixed diffs, and keeps the right
path in more `--no-prefix` diffs. Diffs that git writes with its default
settings read as before.

### Changed

- **Install lines pin 0.4.1.** The README and the Getting Started
  article depend on `.upToNextMinor(from: "0.4.1")`.
- **The source is reformatted**, with the parser's types in files of
  their own.

### Fixed

- **Directories named like a prefix are kept.** In the output of
  `git diff --no-prefix`, added and deleted files keep a literal first
  directory named `a`, `b`, `c`, `i`, `o` or `w`. Adding `a/New.swift`
  no longer marks `New.swift` at the repository root as changed.
- **A cut-short hunk ends at the next plain file.** When a hunk stops
  before its line counts are used up and a plain `diff -u` file follows,
  the hunk no longer takes that file's `---`, `+++` and `@@ -` lines for
  its own content. The next file is read as usual, and the hunk is
  reported as `hunkCutShort`. The exception is a hunk that lacks exactly
  one line on each side and has no other damage: the next file's `---`
  and `+++` lines still complete it, as in `git apply`.
- **Damaged hunks add fewer files that aren't in the diff.** After a hunk
  header that can't be read, or a hunk that declares too few lines, a
  leftover deleted line that starts with `-- ` and an added one that
  starts with `++ ` look like a file's `---` and `+++` lines. In a
  `diff --git` file, they now start another file only right before a
  `@@ -` line, as in `git apply`. So a plain `diff -u` file after a
  `diff --git` file is missed when its first hunk header doesn't start
  with `@@ -`, and its later hunks count as the `diff --git` file's.
  `git apply` skips such a file too, but rejects the diff if the file has
  later hunks. In a plain diff, the two lines need the `@@ -` line only
  when they follow other leftover lines or the unreadable header, with
  nothing else since the hunk. Elsewhere there they still start a file by
  themselves, so that a file isn't lost when its own hunk header is
  damaged.
- **Plain files after a combined diff are read.** The plain `diff -u`
  files after a `diff --cc` or `diff --combined` file are no longer
  skipped with it, so a stray `diff --cc` line doesn't hide them.
- **Only `\ ` marks a missing final newline.** In a hunk, or right after
  one, a line that starts with a backslash but no space after it is no
  longer taken for `\ No newline at end of file`. It's read like any
  other line there that doesn't belong in a hunk. Inside a combined
  diff's hunks, which are only counted, it still is a marker.

## 0.4.0 — 2026-11-20

A rename: in a name, "lines" now means lines of text, and the API that
holds line numbers says so. It's the first release the release
workflow makes, and the first tagged with a `v`, `v0.4.0`; the tags up
to `0.3.0` keep theirs without one, and SwiftPM reads both.

### Breaking changes

- **The line-number API is renamed.** In a name, "lines" now means
  lines of text; a set, list or per-file map of line numbers is
  `…LineNumbers` (marosoaie/steward-lang-swift#26). This is a plain
  rename: the old names are gone, with no deprecated forms.

  | Before | After |
  |---|---|
  | `ChangedLines` | `ChangedLineNumbers` |
  | `ChangedLines.Collector` | `ChangedLineNumbers.Collector` |
  | `ChangedLines.Collector.changedLines` | `ChangedLineNumbers.Collector.changedLineNumbers` |
  | `LineRangeSet.allLines` | `LineRangeSet.allLineNumbers` |

  Names that hold text, counts or a single number keep theirs:
  `DiffFile.lines`, `DiffHunk.lines`, `LineRangeSet`, `lineCount`,
  `contains(line:in:tolerance:)` and the like.

### Changed

- **Install lines pin 0.4.** The README and the Getting Started article
  depend on `.upToNextMinor(from: "0.4.0")`.

## 0.3.0 — 2026-11-13

The API review before 1.0: two older entry points go, coloured diffs
parse, and damage reasons can grow in minor releases.

### Breaking changes

- **`DiffParser` is removed.** Stream changed lines through
  `DiffEventParser(consumer: ChangedLines.Collector())` and
  `finalize().changedLines`, as `DiffSummary` and `Diff` stream.
  `ChangedLines(diff:)` stays.
- **`ChangedLines.lines(in:)` is removed.** Use `ranges(in:)`, or
  `files[path]?.allLines` for the expanded list.
- **`DamageReport.Reason` is `@nonexhaustive`** (from Swift 6.2.3, which
  brought the attribute), so a `switch` over it needs an
  `@unknown default`, and minor releases can add reasons.

### Changed

- **Install lines pin 0.3.** The README and the Getting Started article
  depend on `.upToNextMinor(from: "0.3.0")`.

### Fixed

- **Coloured diffs parse.** Output of `git diff --color`, or of git with
  `color.ui=always`, read as no files and no damage. The parser now
  removes git's colour codes, so it parses as the plain diff does, and
  the full model renders it back plain.

## 0.2.1 — 2026-11-03

A documentation release: the API and behaviour are 0.2.0's. It's
GitDiffKit's first immutable release, so its tag can't be moved or
deleted.

### Changed

- **Install lines pin a minor release.** The README and the Getting
  Started article depend on `.upToNextMinor(from: "0.2.1")`, since until
  1.0 a minor release may break the API.
- **Coloured diffs are documented.** Output of `git diff --color`, or
  of git with `color.ui=always`, reads as no files and no damage, since
  an escape code starts every header line. The parser and the
  collectors now say so, and say to pass `--no-color`.

## 0.2.0 — 2026-10-26

GitDiffKit grows from changed-line ranges into a layered diff model: a
streaming event parser at the bottom, with three collectors on top —
`ChangedLines`, a per-file `DiffSummary`, and the full `Diff`, which
renders git's output back byte for byte. It now builds on Linux and
every Apple platform.

### Breaking changes

- **Platforms.** On Apple platforms, GitDiffKit needs the 26 releases
  (macOS, iOS, tvOS, watchOS, and visionOS 26), whose standard library
  has `Span`; 0.1.0 needed macOS 14. Linux, newly supported, has no
  floor.
- **`DiffParser.consume(_: Data)` is removed**, since the library no
  longer imports Foundation. Pass `[UInt8](data)` instead.

### Added

- **Linux support**, tested in CI on Ubuntu with the `swift:6.2` image,
  and support for iOS, tvOS, watchOS, and visionOS.
- **The event layer.** `DiffEventParser<Consumer>` streams a diff in
  chunks of any size and calls a `DiffEventConsumer`'s `mutating`
  methods: `beginFile`, `beginHunk`, `line`, `noNewlineAtEndOfFile`,
  `binaryPatchLine`, `endFile`, `unrecognizedLine`, `damage`, and
  `noNewlineAtEndOfInput`. Every method has an empty default. Line
  content arrives as a `Span<UInt8>` into the parser's buffers;
  `[UInt8](copying:)` and `String(decodingLossily:)` copy it out.
- **File headers.** `FileHeader` reads git's extended headers: the
  file's `Change` (added, deleted, modified, renamed or copied with
  their similarity), old and new `DiffPath`s (exact bytes, quoting
  undone), `FileMode`s and `modeChanged`, `ObjectID`s (SHA-1 or
  SHA-256, abbreviated or full), a rewrite's dissimilarity, whether the
  file is binary, and its `Format`: git, combined, or plain unified.
  `HunkHeader` and `LineInfo` describe hunks and lines, with flags for
  a line's `\r`, truncation, and a missing marker column.
- **`DiffSummary`**: each file's header with its added and deleted line
  counts, what `git apply --summary` and `--numstat` report, with
  memory that grows with the file count only.
- **`Diff`, the full model**: every file's raw header, hunks
  (`DiffHunk`), lines with their content (`DiffLine`), binary patch
  lines, and the unrecognized lines around them (`DiffTextLine`), plus
  the text before the first file. Its memory grows with the diff's
  content, about 2.5× its size.
- **Rendering.** `Diff.render(_:)` writes the full model back as unified
  diff text in chunks, and `[UInt8](rendering:)` builds it whole; for
  git's output, the text is the input byte for byte, except a merge's
  combined diff, whose hunks the model doesn't keep.
- **Damage reports.** Damaged input produces a `DamageReport` event with
  its reason, input line, file, and severity: `info` for a local
  recovery, `error` for an abandoned file. `DiffSummary` and `Diff`
  keep every report.
- **`ParsingOptions`**, whose `maximumLineLength` sets the line cap
  (1 MiB by default). The full model's entry points, `Diff(diff:)` and
  `DiffEventParser<Diff.Collector>()`, raise it to 64 MiB
  (`ParsingOptions.fullModel`).
- **`ChangedLines.Collector`**, the consumer behind `DiffParser`, for
  use with `DiffEventParser`.
- **Hostile-input testing**: seeded mutation tests of the real diffs and
  of a corpus of special cases, and a libFuzzer target that Linux CI runs
  for a minute on every change, check that damaged input never traps,
  gives the same result for any chunking, and leaves the files it
  doesn't touch as they parse clean.
- **Documentation**: a DocC catalog with articles on getting started,
  choosing a collector, streaming, and damaged input, whose samples are
  compiled and run by the tests; this changelog, CONTRIBUTING.md, and
  SECURITY.md.

### Changed

- `ChangedLines` and `DiffParser` are built on the event layer. On git's
  own output their results are unchanged, which was checked on the Linux
  kernel, redis, and swift-argument-parser diffs.
- **Combined diffs of merges** (`diff --cc`, `diff --combined`) are
  recognized and skipped: they add no lines to `ChangedLines`, and their
  content can no longer be mistaken for file headers. For the lines a
  merge changed, diff it against its first parent
  (`--diff-merges=first-parent`).
- **Plain diffs** (`diff -uN`, `diff -ruN`): a Unix-epoch timestamp
  with a time zone, as GNU diff writes it, marks the file created or
  deleted, as `git apply` reads it. Apple's diff writes no zone, so
  neither reads its files as created or deleted.
- **Bounded headers.** A file's header block over 64 lines or 1 MiB
  abandons the file instead of growing a buffer without limit.
- Damaged input that git never writes is read the way `git apply` reads
  it:
  - a lone `+++` line no longer starts a file;
  - an unusable `+++` path falls back to the name on the `diff --git`
    line, and hunks under a `diff --git` line with no `+++` line are
    recorded under that name;
  - a `Binary files … differ` line outside a header no longer resets
    the current path;
  - an abandoned file's lines are dropped;
  - a file whose epoch timestamp deletes it records no lines, even if
    it adds some.
- `ChangedLines` documents that its `String` keys compare by Unicode
  canonical equivalence: the NFC and NFD spellings of one name, which
  git treats as two paths, share a key.

### Fixed

- `ChangedLines` and `DiffParser` no longer take quadratic time on added
  lines out of order: hunks that run backwards, or a path seen again
  below its earlier lines, as a hostile `git log -p` can write them.
  160,000 one-line hunks running backwards took 8.5 s; they now cost
  O(n log n), as lines in order do. `LineRangeSet.init(_:)` sorts and
  merges once instead of inserting one range at a time.

## 0.1.0 — 2026-10-23

The first release: `DiffParser` and `ChangedLines(diff:)` stream a
unified diff into the new-side line numbers each file adds, stored as
merged ranges (`LineRangeSet`), on macOS 14 and later.
