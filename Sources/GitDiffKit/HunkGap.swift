/// What the parser read outside a hunk since the last one, or since the
/// file's header. It shows whether a `---`/`+++` pair there can be a
/// damaged hunk's own content.
enum HunkGap: Sendable {
    /// Nothing: `git apply` takes a `@@ -` line here for a hunk, and rejects
    /// the diff if it can't read it.
    case empty
    /// Text, which `git apply` skips, and what follows it.
    case text
    /// Only lines that read as a hunk's content, so the hunk may declare too
    /// few, or a hunk header that can't be read before them.
    case leftovers
    /// A git diff's hunk header that `git apply` rejects, and what follows
    /// it.
    case rejectedHunk
}
