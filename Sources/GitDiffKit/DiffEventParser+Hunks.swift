extension DiffEventParser {
    /// Starts a hunk at its `@@` line; outside a file, it is counted so its
    /// content can't be read as headers, but sends no events.
    mutating func beginHunk(_ line: RawLine) {
        if case .combined(_, let parents) = file {
            return beginCombinedHunk(line, parents: parents)
        }
        guard let parsed = HunkHeader.parse(line.bytes) else {
            report(.malformedHunkHeader)
            return unrecognized(line)
        }
        let isOpen = if case .open = file { true } else { false }
        hunk.remainingOld = parsed.header.oldCount
        hunk.remainingNew = parsed.header.newCount
        hunk.oldLine = parsed.header.oldStart
        hunk.newLine = parsed.header.newStart
        hunk.emitsEvents = isOpen
        hunk.reportsDamage = isOpen
        hunk.isCombined = false
        hunk.isDamaged = false
        if isOpen {
            var header = parsed.header
            header.endsWithCarriageReturn = line.endsWithCarriageReturn
            let heading = parsed.heading
            consumer.beginHunk(header, heading: heading.span)
        } else if case .none = file {
            report(.hunkWithoutFile)
        }
    }

    /// One line inside a hunk. Each marker must have budget on its own side,
    /// or a malformed hunk could invent lines its counts never promised (a
    /// `+` in a deletion-only hunk); a line the budgets can't absorb ends
    /// the hunk and is read again outside it. A corrupted count that has
    /// room for the next file's header can't swallow it either: a `diff `
    /// line ends the hunk, and so does a plain diff's `---`/`+++` pair (see
    /// `settleHeldPair(before:)`).
    ///
    /// One flat switch on the marker byte (complexity above the lint
    /// threshold): it runs for every content line, and splitting it would
    /// add a call per line on the hottest path.
    mutating func processHunkLine(_ line: RawLine) { // swiftlint:disable:this cyclomatic_complexity
        if hunk.heldPair != nil {
            return settleHeldPair(before: line)
        }
        let bytes = line.bytes
        switch bytes.first {
        case UInt8(ascii: "+"):
            guard hunk.remainingNew > 0 else { return endHunkEarly(line) }
            emit(.addition, content: bytes.dropFirst(), of: line)
            hunk.newLine += 1
            hunk.remainingNew -= 1
        case UInt8(ascii: "-"):
            guard hunk.remainingOld > 0 else { return endHunkEarly(line) }
            if bytes.starts(with: DiffSyntax.oldSidePrefix) {
                // The next file's header, if the hunk was cut short.
                hunk.heldPair = HunkState.HeldPair(oldSide: sideLine(line, prefix: DiffSyntax.oldSidePrefix))
                return
            }
            emitDeletion(line)
        case UInt8(ascii: " "):
            guard hunk.remainingOld > 0, hunk.remainingNew > 0 else { return endHunkEarly(line) }
            emitContext(content: bytes.dropFirst(), of: line)
        case UInt8(ascii: "\\") where bytes.starts(with: DiffSyntax.noNewlinePrefix):
            if !takeNoNewlineMarker(line) {
                reportInHunk(.misplacedNoNewlineMarker)
            }
        case UInt8(ascii: "d") where bytes.starts(with: DiffSyntax.diffPrefix):
            // Well-formed content always has a marker, so a `diff ` line
            // mid-hunk means the hunk was truncated.
            endHunkEarly(line)
        default:
            // Trailing-whitespace stripping turns " " into "", so any other
            // line is context, as `git apply` takes it.
            guard hunk.remainingOld > 0, hunk.remainingNew > 0 else { return endHunkEarly(line) }
            if !bytes.isEmpty {
                reportInHunk(.missingLineMarker)
            }
            emitContext(content: bytes, of: line, hasNoMarker: true)
        }
    }

    /// Settles what the held `--- ` line is at `line`, the one after it; a
    /// `+++ ` line is held as well, and settles both one line later.
    ///
    /// The pair can be a deletion and an addition. Before a `@@ -` line,
    /// which is never content, it's the next file's header, unless it is
    /// exactly what an undamaged hunk still lacks: then the hunk is
    /// complete, and the `@@ -` line starts the file's next one, as in
    /// `git apply`.
    private mutating func settleHeldPair(before line: RawLine) {
        guard let pair = hunk.heldPair else { return }
        if pair.newSide == nil, line.bytes.starts(with: DiffSyntax.newSidePrefix) {
            let newSide = sideLine(line, prefix: DiffSyntax.newSidePrefix)
            hunk.heldPair?.newSide = newSide
            return
        }
        // Events and damage belong to the line they come from, so the
        // number goes back to the pair's lines and forward again.
        lineNumber -= 1
        guard let newSide = pair.newSide, startsNextFile(oldSide: pair.oldSide, newSide: newSide, before: line) else {
            takeHeldPairAsContent()
            lineNumber += 1
            return dispatch(line)
        }
        hunk.heldPair = nil
        lineNumber -= 1
        endHunkCutShort()
        lineNumber += 1
        startPlainFile(oldSide: pair.oldSide, newSide: newSide)
        // From the top, since the next file reads its own colour codes.
        processLine(lineWithColourCodes ?? line)
    }

    /// Whether the held pair is the next file's header. `line` starts a hunk
    /// if it does so to either file: this one has read it already, and the
    /// next one also removes its codes if the pair is coloured.
    private func startsNextFile(oldSide: SideLine, newSide: SideLine, before line: RawLine) -> Bool {
        let completesHunk = hunk.remainingOld == 1 && hunk.remainingNew == 1 && !hunk.isDamaged
        // The first byte rules out most lines before a search for codes. A
        // line that came with one in front has lost it already.
        guard !completesHunk, line.bytes.first == HunkHeader.opening.first else { return false }
        let bytes = oldSide.isColoured || newSide.isColoured
            ? Self.removingColourCodes(from: line.bytes) : line.bytes
        return bytes.starts(with: HunkHeader.opening)
    }

    /// Takes the held lines, if any, as the hunk's content. The last of them
    /// is the current line.
    mutating func takeHeldPairAsContent() {
        guard let pair = hunk.heldPair.take() else { return }
        guard let newSide = pair.newSide else { return emitDeletion(pair.oldSide.content) }
        lineNumber -= 1
        emitDeletion(pair.oldSide.content)
        lineNumber += 1
        // The deletion may have been the hunk's last line.
        dispatch(newSide.content)
    }

    private mutating func reportInHunk(_ reason: DamageReport.Reason) {
        hunk.isDamaged = true
        if hunk.reportsDamage {
            report(reason)
        }
    }

    private mutating func emitDeletion(_ line: RawLine) {
        emit(.deletion, content: line.bytes.dropFirst(), of: line)
        hunk.oldLine += 1
        hunk.remainingOld -= 1
    }

    private mutating func emitContext(content: ArraySlice<UInt8>, of line: RawLine, hasNoMarker: Bool = false) {
        emit(.context, content: content, of: line, hasNoMarker: hasNoMarker)
        hunk.oldLine += 1
        hunk.newLine += 1
        hunk.remainingOld -= 1
        hunk.remainingNew -= 1
    }

    private mutating func emit(
        _ kind: LineInfo.Kind,
        content: ArraySlice<UInt8>,
        of line: RawLine,
        hasNoMarker: Bool = false,
    ) {
        hunk.lastContentLine = lineNumber
        guard hunk.emitsEvents else { return }
        let info = LineInfo(
            kind: kind,
            oldNumber: kind == .addition ? nil : hunk.oldLine,
            newNumber: kind == .deletion ? nil : hunk.newLine,
            endsWithCarriageReturn: line.endsWithCarriageReturn,
            isTruncated: line.isTruncated,
            hasNoMarker: hasNoMarker,
        )
        consumer.line(info, content: content.span)
    }

    /// Takes `marker`, a `\ No newline at end of file` line, if it directly
    /// follows a content line; the event goes out only if that line's did.
    mutating func takeNoNewlineMarker(_ marker: RawLine) -> Bool {
        guard hunk.lastContentLine == lineNumber - 1 else { return false }
        hunk.lastContentLine = -1
        if hunk.emitsEvents {
            consumer.noNewlineAtEndOfFile(endsWithCarriageReturn: marker.endsWithCarriageReturn)
        }
        return true
    }

    /// Ends a hunk whose counts aren't used up and reads `line` again
    /// outside it.
    mutating func endHunkEarly(_ line: RawLine) {
        endHunkCutShort()
        processOutsideHunk(line)
    }

    mutating func endHunkCutShort() {
        if hunk.reportsDamage {
            report(.hunkCutShort)
        }
        hunk.close()
    }
}
