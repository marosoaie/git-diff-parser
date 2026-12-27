# Dangerfile

This repository's own pull request checks, run by
[Steward](https://github.com/marosoaie/swift-steward) through
[steward-action](https://github.com/marosoaie/steward-action) in
[ci.yml](../.github/workflows/ci.yml)'s `tests-and-lint` job. The rules are
in [`Sources/Dangerfile/Checks.swift`](Sources/Dangerfile/Checks.swift), and
their tests in [`Tests/DangerfileTests`](Tests/DangerfileTests).

It's a package of its own, beside GitDiffKit's: GitDiffKit's
`Package.swift` never names it, so the library still has no dependencies,
and its users never fetch Steward. It depends on swift-steward 0.6.x, at
the release `Package.resolved` pins, as Steward's
[quickstart](https://github.com/marosoaie/swift-steward/blob/main/docs/quickstart.md)
sets a Dangerfile up; `swift package update --package-path Dangerfile`
takes 0.6.x's fixes. The rules about the library's Swift source come from
[steward-lang-swift](https://github.com/marosoaie/steward-lang-swift)
0.7.x, which parses with swift-syntax and builds against Steward 0.6, so
moving to Steward's next minor release waits for a steward-lang-swift
release that takes it.

From the repository's root:

```sh
swift test --package-path Dangerfile   # the rules' tests
(
  directory=$(mktemp -d) || exit 1
  trap 'rm -f "$directory/build.log" "$directory/swiftlint.log" && rmdir "$directory"' EXIT
  set -o pipefail
  result=0
  swift build --build-tests -Xswiftc -warnings-as-errors 2>&1 | tee "$directory/build.log" || result=$?
  scripts/style | tee "$directory/swiftlint.log" || result=$?
  STEWARD_LOG_DIR="$directory" swift run --package-path Dangerfile Dangerfile --base origin/main || result=$?
  exit "$result"
)
```

The subshell returns a failure if any check fails. Steward still reports
diagnostics on changed lines after a failed build. CI passes a fresh directory
under `RUNNER_TEMP` to all three steps. GitHub Actions requires `STEWARD_LOG_DIR`. Without it, local runs
read both files from the repository root. A missing log fails the rule.
