/// The hunk being read, and what's left of its declared ranges.
struct HunkState: Sendable {
    var remainingOld = 0
    var remainingNew = 0
    var oldLine = 0
    var newLine = 0
    /// Whether line events go out; false for a hunk with no file to
    /// deliver them to, and for a combined file's hunks.
    var emitsEvents = false
    /// Whether damage inside the hunk is reported; false when the hunk's
    /// own report (no file) or the file's (abandoned) already covers it.
    var reportsDamage = false
    var isCombined = false
    /// A combined hunk's remaining lines per parent; `remainingOld` holds
    /// their sum, so `isOpen` covers both kinds.
    var parentRemaining: [Int] = []
    /// The input line number of the last content line, so a
    /// `\ No newline at end of file` can check that it follows one.
    var lastContentLine = -1
    /// Whether a line inside the hunk was damaged, so its counts can't
    /// show that it's complete.
    var isDamaged = false
    /// Lines that are the hunk's content or the next file's header, held
    /// back, and not counted, until the line after them shows which.
    var heldPair: HeldPair?

    /// A `--- ` line, and the `+++ ` line after it.
    struct HeldPair: Sendable {
        var oldSide: RawLine
        var newSide: RawLine?
        /// Whether colour codes were removed from either line.
        var isColoured = false
    }

    var isOpen: Bool { remainingOld > 0 || remainingNew > 0 }

    /// Whether a `---`/`+++` pair would complete the hunk, as in
    /// `git apply`, so it can't be the next file's header.
    var lacksOneLineOnEachSide: Bool { remainingOld == 1 && remainingNew == 1 && !isDamaged }

    mutating func close() {
        remainingOld = 0
        remainingNew = 0
        parentRemaining.removeAll(keepingCapacity: true)
    }
}
