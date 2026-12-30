# Implementation notes

How the parser works under the hood and how it is validated. For usage, see
the [README](README.md); for contribution conventions, [AGENTS.md](AGENTS.md).

## Streaming design

The diff is parsed as a **byte stream**: callers feed chunks to a parser
(the tests read 4 MiB at a time), so the diff never has to fit in memory.
Chunks may split lines — or multi-byte UTF-8 characters — anywhere; results
are byte-for-byte identical for any chunking (tested down to 1-byte chunks).
Splitting happens on the `\n` byte, which is unambiguous in UTF-8.

Hot paths operate on `ArraySlice<UInt8>`; `String` is only reached after a
cheap byte-level prefix check. Hunk headers are parsed with a hand-rolled
digit scanner that stops at 2⁴⁸, far above any real line number and far
below overflow, so corrupt input rejects the header instead of trapping.

### Events, then collectors

Parsing is layered (see [docs/diff-model.md](docs/diff-model.md)):

- `DiffEventParser<Consumer>` splits lines, reads headers and hunks, and
  calls a `DiffEventConsumer`'s `mutating` methods: `beginFile`,
  `beginHunk`, `line`, `noNewlineAtEndOfFile`, `binaryPatchLine`, `endFile`,
  `unrecognizedLine`, `damage`, and, last, `noNewlineAtEndOfInput`. Line content arrives as a `Span<UInt8>`
  into the parser's buffers, valid only during the call, so the event layer
  allocates nothing per line. The consumer is a generic parameter, so the
  calls specialize and inline.
- Collectors are consumers that keep what they need, from least to most:
  - `ChangedLineNumbers.Collector` records added lines per file.
  - `DiffSummary.Collector` keeps each file's `FileHeader` and its added
    and deleted line counts. Its memory grows with the file count, not the
    content.
  - `Diff.Collector` keeps everything: the full model, `Diff`, whose
    memory grows with the diff's content (about 2.5× its size). Its entry
    points raise the line cap to 64 MiB (`ParsingOptions.fullModel`).
  The summary and the full model keep every damage report in input order.

The full model stores each file packed rather than one allocation per line
(design doc D8). Hunk line content goes back to back into one byte arena
per file, so a line is a 32-byte record — old and new number, the offset
where its content ends (it starts where the previous line's ends), and a
two bytes of flags — and everything else (raw header, headings, binary
patch lines, unrecognized lines) into a second arena, with records of
offsets.
Offsets are `Int`, so there is no per-file size limit to police. The
public collections (`DiffFile.Hunks`, `Lines`, `TextLines`) build their
elements on access, with content as slices of the arenas, so an element
can't be read against the wrong file's storage. Unrecognized lines keep
their position: before the first file in `Diff.preamble`, inside a file
before its first hunk (`leadingLines`) or after the hunk they follow
(`trailingLines`).

`Diff.render(_:)` writes the model back as unified diff text, in 64 KiB
chunks handed to a closure, and `[UInt8](rendering:)` builds it whole. For
git's output the text is the input byte for byte, because every byte lands
somewhere: raw header blocks verbatim, unrecognized lines at their
positions, hunk headers with their implicit counts, and the `\r` of every
line as a flag — content, hunk header, and no-newline marker alike — plus
context lines written without their space (`diff.suppressBlankEmpty`) and
whether the input's last line ended in `\n`. A file renders from its raw
header, never from its `FileHeader`. Each flush keeps the buffer's last
byte back, so a final newline the input lacked can still be dropped,
however the chunks fell. What the model doesn't keep can't come back:
combined diffs' hunks, damaged files, bytes past the line cap, a
localized no-newline marker's wording, and leading zeros in hunk numbers.

The parser's working memory is bounded whatever the input: the line carry
buffer by the line cap (`ParsingOptions.maximumLineLength`), as are the
one or two lines held back to see what follows them, and the raw
header block — kept verbatim for `beginFile`'s `rawHeader` — by 64 lines
and 1 MiB. A header over either bound abandons its file.

Damage never throws or traps. The parser repairs locally (a hunk cut short,
a line without a marker, a header value that doesn't parse) or abandons the
file (`headerTooLarge`, `tooManyParents`) and reports it as a `damage`
event with a severity, the input line number, and the file's header as far
as it was read. While a file is abandoned, further reports for it are
suppressed. The library never logs; tools decide what to show.

A hunk's counts say where it ends, so a count that is too large would let
it take the next file's header for content. A `diff ` line ends any hunk.
A plain `diff -u` has none, and its `---` and `+++` lines also read as a
deletion and an addition, so the parser holds such a pair back until the
line after it. A `@@ -` line there can't be content, so the pair starts a
file, unless it's exactly what the hunk still lacks: that hunk is
complete, as `git apply` reads it. The counts of a hunk with a damaged
line, or with lines on both sides of a file that git takes as new or
deleted, don't show that. (`git apply` also rejects a no-newline marker
under 12 bytes; the parser takes any, so it's not a damaged line.)

Counts that are too small, or a hunk header that can't be read, do the
opposite: they leave the hunk's lines outside it, where a deletion and an
addition can read as a file's header. So the parser holds a pair back
there too, and it starts a file only before a `@@ -` line, as in `git
apply`. After a plain diff's file, or before any file, the pair is enough
by itself, so a file isn't lost when its own hunk header is damaged,
unless only content lines are between it and the last hunk. A git diff's
files start at a `diff ` line, so in one a pair is content inside any
hunk, and anywhere after a hunk header that `git apply` rejects, up to
the next hunk or `diff ` line. That gives up a plain diff's file right
after such damage; `git apply` rejects those inputs as a whole. If a
hunk's counts are too small and what they leave out ends in a deletion
and an addition like that, right before the next hunk, nothing tells them
from a file, for `git apply` either.

Combined diffs (`diff --cc`/`--combined`) are recognized and skipped: each
file gets `beginFile` with format `.combined(parents:)` and `endFile`, while
its hunks are only counted, against one budget per parent, so their content
can't be mistaken for headers or another file's lines. An abandoned combined
file (too many parents, or a header over its bounds) can't be counted, so
everything up to the next file is dropped instead. No line of a combined
diff starts with `@@ -`, so a `---`/`+++` pair right before one starts a
plain diff's file wherever it is, and a stray `diff --cc` line hides none.

Plain `diff -N` output marks a missing file with a Unix-epoch timestamp;
as `git apply` does, an epoch on the old side makes the file an addition
and on the new side a deletion, in any zone, but only when the zone is
written out (GNU diff writes it; Apple's diff doesn't, and git doesn't read
those either).

Coloured output (`--color`, `color.ui=always`) loses its SGR escape
codes before dispatch. A line is stripped if its first byte is `ESC`, so
a plain diff pays one compare per line, or if it's in a file whose first
line, or either line of a plain diff's `---`/`+++` pair, had codes,
since git ends even context lines with a reset. (So does a hunk header
with codes right after such a pair, if the file before it was coloured.)
A `diff ` line that ends with that reset is stripped when its file
starts, since with `color.diff.meta=normal` the reset is its only code.
A CRLF line's `\r`, which git writes before that reset, is moved back to
the line ending. Codes alone after the last newline are dropped, so the
input ends at that newline: as an empty unterminated line they'd render
as nothing. In a plain diff only commit text or damage can start a line
with `ESC`, so the codes a file's content holds are kept; a coloured
line's own codes go with git's.

Changed lines are stored as sorted, merged ranges (`LineRangeSet`) rather
than per-line sets, so memory scales with the number of *edits*, not lines:
a full-file rewrite is a single range. Membership tests are binary searches,
with tolerance comparisons ordered so extreme values cannot overflow.

The library itself doesn't import Foundation. One Foundation trap worth
knowing when a caller feeds it from a file on Darwin: `FileHandle.read`
returns autoreleased `Data`, so wrap each read iteration in `autoreleasepool`
— without it the chunks accumulate until process exit and streaming silently
degrades to whole-file memory. Linux has no autorelease pool and no such
trap.

Individual lines are processed truncated to the line cap, 1 MiB by default
(uniformly, so results stay chunking-independent), and flagged
`isTruncated`. This caps the carry buffer a pathological newline-free input
could otherwise grow without limit. A `\r` before the `\n` is stripped and
flagged per line, the same for any chunking, so CRLF diffs parse like LF
ones; a last line without `\n` is flagged by `noNewlineAtEndOfInput`.

## Performance

Measured on real-world input (Apple Silicon, release build) — the Linux
kernel v6.6 → v6.7 release diff, one of the largest diffs in open source,
plus a 6× concatenation of it. Numbers come from the `changes` command of
[swift-steward](https://github.com/marosoaie/swift-steward)'s CLI, a thin
wrapper that reads the file in 4 MiB chunks and prints JSON:

| Input | Size | Time | Peak RSS |
|---|---|---|---|
| kernel 6.6→6.7 diff (12,057 files, 906k added lines) | 70 MB | 0.2 s | 67 MB |
| 6× concatenated kernel diff | 422 MB | 0.7 s | 67 MB |
| same, piped through stdin | 422 MB | 0.7 s | 67 MB |

Peak memory is flat from 70 MB to 422 MB of input — the residual is the
result itself (12k paths, ~250k ranges), not the diff. Measurements use
`/usr/bin/time -l` on release builds; performance-relevant changes are
re-benchmarked on these fixtures before merging (see AGENTS.md).

The collectors compared, on the library alone (a release harness reading
4 MiB chunks, without the CLI's JSON; Apple M4, Swift 6.4, step 2.5):

| Collector | kernel diff (74 MB, 13,479 files) | 6× kernel diff (443 MB) |
|---|---|---|
| `ChangedLineNumbers` | 0.11 s, 22 MB | 0.56 s, 19 MB |
| `DiffSummary` | 0.13 s, 24 MB | 0.76 s, 59 MB |
| `Diff` (full model) | 0.20 s, 187 MB | 1.25 s, 1.1 GB |

`ChangedLineNumbers` stays flat; the summary grows with the file count (about
500 bytes per file: its header, two paths, and array slack); the full
model grows with the content, peaking at about 2.5× the diff.

Rendering the kernel diff's model back (same harness, step 2.6) takes
about 90 ms on top of the parse, and streaming it costs no memory beyond
the model's: parse and `render(_:)` to standard output run in 0.29 s and
peak at 188 MB. `[UInt8](rendering:)` holds the whole text as well, with
its array's growth slack: 0.39 s, 381 MB.

## Validation against real-world diffs

`swift test` runs two kinds of suites:

- **Unit and fixture tests** — parser edge cases (renames, quoted paths,
  CRLF, chunk boundaries, diff-syntax-lookalike content, malformed and
  hostile input) plus a committed real PR diff (swiftlang/swift #70000) with
  independently verified expectations.
- **Real-world large-diff tests** — parse the Linux kernel v6.6→v6.7 release
  patch (~70 MB), GitHub's redis 7.0→7.2 compare diff (renames), and
  swift-argument-parser's 1.0→1.5 compare diff, then cross-check every
  per-file changed-line count against git's own patch parser
  (`git apply --numstat`) as an independent oracle; the summary's headers
  and both counts against `git apply --summary` and `--numstat -z`; the
  full model's counts against `--numstat -z` and its contents against the
  event stream; and the full model renders each diff back to its input,
  byte for byte. Fixtures are downloaded
  from their canonical URLs and cached in
  `~/Library/Caches/git-diff-parser-tests/` (on Linux,
  `$XDG_CACHE_HOME/git-diff-parser-tests/`, falling back to `~/.cache`);
  cache entries are re-validated
  before use. Nothing large is committed to the repo — keeping the clone
  free of Git LFS matters because SwiftPM consumers clone it on machines
  that may have broken or absent `git-lfs` setups.

- **The git oracle repository** — two commits built with
  `git fast-import`, so paths can hold any bytes, holding every kind of
  change the headers describe (creations, deletions, renames, copies,
  rewrites, mode changes, symlinks, a gitlink, binary files) and every
  line ending (CRLF content, missing final newlines, empty context
  lines). Each of several `git diff` variants is checked against
  `git apply --summary` and `--numstat -z`, against `git ls-tree` for
  every path, mode, and object ID, and for the round trip: the rendering
  is git's diff byte for byte, and with `--binary`, `git apply --cached`
  of it turns the old tree into exactly the new one. `git show`,
  `git log -p`, and `git format-patch` output render back too.

- **Opt-in oracles** — two suites that run only when asked: one checks
  every commit of local clones against `git show --numstat`, the other
  real GitHub pull requests against GitHub's per-file counts.
  See [Running the oracles](#running-the-oracles) for both recipes.

Set `GIT_DIFF_PARSER_SKIP_NETWORK_TESTS=1` to skip the real-world suite
(e.g. in offline environments). Tests pass under both `swift test` and
Xcode/`xcodebuild test`, whose build-product layouts differ.

## Concurrency and safety posture

Every target builds with Swift 6.2 strict concurrency plus
`ExistentialAny`, `MemberImportVisibility`, `InferIsolatedConformances`,
`NonisolatedNonsendingByDefault`, and `strictMemorySafety()`; the build is
kept warning-free. Swift 6.2.3 brought `@nonexhaustive`, so it sits in
`#if hasAttribute(nonexhaustive)`, and earlier 6.2 compilers build the
enum without it. Model types are `Sendable`. The library never throws on
malformed input — damage stays contained to the malformed file (truncated
hunks recover at the next file header).

## Running the oracles

### Every commit of local clones

`OracleSweepTests`, off unless `GIT_DIFF_PARSER_SWEEP_CLONES` lists clones
(separated by colons). For every commit reachable from each clone's
`HEAD` it compares the summary of `git show`'s output with
`git show --numstat`, file by file, merges against their first parent and
with copy detection on (`--diff-merges=first-parent --find-copies`). It
also requires that neither the summary nor the full model reports damage
and that the full model renders `git show`'s output back byte for byte.
Git's configuration is shut out (`GIT_CONFIG_GLOBAL=/dev/null`,
`GIT_CONFIG_NOSYSTEM=1`). Each clone's commits are split across one test
case per core.

The clones were picked for what the committed fixtures lack, and the
sweep counts what it saw, so the table says what each one exercised:

| Repository | Branch and head swept | Commits | Dates | Most of what it adds |
|---|---|---|---|---|
| [git/git](https://github.com/git/git) | `master` 37b3475fb530 | 82,605 | 2005-04 to 2026-10 | 4,653 renames, 288 copies, 599 symlinks, 328 mode changes; a 17.7 MB commit |
| [obsproject/obs-studio](https://github.com/obsproject/obs-studio) | `master` 2735cc48ce60 | 15,816 | 2013-09 to 2026-10 | 480 submodule changes, 746 binary files |
| [vitejs/vite](https://github.com/vitejs/vite) | `main` cce559ab158c | 9,846 | 2020-04 to 2026-10 | A monorepo's lockfile and renames (1,480); 21 quoted paths |
| [ReactiveCocoa/ReactiveCocoa](https://github.com/ReactiveCocoa/ReactiveCocoa) | `master` f2d9bd56ae9f | 8,662 | 2012-03 to 2024-05 | 777 submodule changes, 3,312 renames, Xcode projects |
| [lodash/lodash](https://github.com/lodash/lodash) | `main` 2b5e6f7399a7 | 7,710 | 2009-10 to 2026-09 | Generated builds (to 2.4 MB a commit), 26,746 CRLF lines, 133 mode changes |
| [CyC2018/CS-Notes](https://github.com/CyC2018/CS-Notes) | `master` b07e0972aff9 | 4,274 | 2018-02 to 2026-10 | 19,396 quoted (non-ASCII) paths, 24,606 binary files, 472,227 CRLF and 27,892 non-UTF-8 lines |
| [sharkdp/bat](https://github.com/sharkdp/bat) | `master` a9aa73d21545 | 4,062 | 2018-04 to 2026-10 | 522 submodule changes, and the sweep's only 2 paths that aren't UTF-8 |
| [axios/axios](https://github.com/axios/axios) | `v1.x` 8f4ed5691168 | 2,257 | 2014-08 to 2026-10 | Lockfiles and built bundles (to 2.7 MB a commit) |
| [JamesNK/Newtonsoft.Json](https://github.com/JamesNK/Newtonsoft.Json) | `master` 52fa3aef1f2c | 1,927 | 2007-09 to 2026-09 | 361,137 CRLF lines, 336 binary files |

Two differences are git's, not the text's, and the test makes them
comparable rather than counting them as mismatches;
`git apply --numstat`, which reads only the text as GitDiffKit does,
agrees with GitDiffKit on both:

- **A type change** (a file replaced by a symlink, say) is two patches
  in the diff, a deletion and a creation of the same path, but one line
  in `git show --numstat`. The test folds the two into one. Seen in
  git.git (the `RelNotes` symlink, 2efbb7f5218d and three more) and vite
  (a0c950e30945).
- **A content-free binary file**, a pure rename, copy or mode change of
  one, has no content in the diff, so the text can't say it is binary;
  `git show` reads the blob and prints `-`, and the test counts git's
  `-` as zero there. Seen in lodash (53326bef33f9, bda869ea54d5) and a
  100% copy in ReactiveCocoa.

To sweep a particular revision, use a fresh bare clone for each repository.
For example, to check Git alone, run the following in the package root.

```sh
C=$(mktemp -d)
git clone --bare --single-branch --branch master https://github.com/git/git.git "$C/git.git"
git -C "$C/git.git" update-ref refs/heads/master 37b3475fb530c14109211faca33716a173db61ed
GIT_DIFF_PARSER_SWEEP_CLONES="$C/git.git" swift test --filter OracleSweepTests
```

Repeat with each branch and revision above and list the clones separated
by colons to reproduce the nine-repository sweep. Budget about 807 MB
and 17 minutes on an M4. Set `GIT_DIFF_PARSER_SWEEP_MAX_COMMITS` to
limit each clone to its newest commits. Failures name the commits and
detail the first five.

### Real pull requests against GitHub

`GitHubPullRequestTests`, off unless `GIT_DIFF_PARSER_GITHUB_ORACLE` is
set. For each listed pull request it compares GitHub's file list
(`GET /repos/{owner}/{repo}/pulls/{number}/files`, additions and
deletions per path) with the summary of the diff GitHub serves for it
(`GET /repos/{owner}/{repo}/pulls/{number}` with
`Accept: application/vnd.github.diff`), and requires no damage and a
byte-for-byte round trip of the full model. Both responses are cached
under the fixture cache in `github-pull-requests/`, as a merged pull
request's diff doesn't change; cases run one at a time, as GitHub asks of
API clients.

A fully cached run needs neither network nor token. For a cold cache,
set `GITHUB_TOKEN` to raise the unauthenticated 60-request hourly limit.
A refused diff fails its case with GitHub's message. Run

```sh
GIT_DIFF_PARSER_GITHUB_ORACLE=1 swift test --filter GitHubPullRequestTests
```

GitHub has refused large diffs with HTTP 406, including requests above
300 files and some above 20,000 lines. These are observations, not strict
line limits. The files endpoint lists at most 3,000 files. It may omit
large patches while retaining counts. Binary files count as zero.
