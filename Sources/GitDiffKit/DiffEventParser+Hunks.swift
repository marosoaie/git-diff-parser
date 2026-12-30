extension DiffEventParser {
    /// Starts a hunk at its `@@` line; outside a file, it is counted so its
    /// content can't be read as headers, but sends no events.
    mutating func beginHunk(_ line: RawLine) {
        if case .combined(_, let parents) = file {
            return beginCombinedHunk(line, parents: parents)
        }
        guard let parsed = HunkHeader.parse(line.bytes) else {
            return rejectHunkHeader(line)
        }
        let isOpen = if case .open = file { true } else { false }
        openHunk(parsed.header, emitsEvents: isOpen)
        if isOpen {
            var header = parsed.header
            header.endsWithCarriageReturn = line.endsWithCarriageReturn
            let heading = parsed.heading
            consumer.beginHunk(header, heading: heading.span)
        } else if case .none = file {
            report(.hunkWithoutFile)
        }
    }

    private mutating func openHunk(_ header: HunkHeader, emitsEvents: Bool) {
        hunk.remainingOld = header.oldCount
        hunk.remainingNew = header.newCount
        hunk.oldLine = header.oldStart
        hunk.newLine = header.newStart
        hunk.emitsEvents = emitsEvents
        hunk.reportsDamage = emitsEvents
        hunk.isCombined = false
        hunk.isDamaged = false
        hunkGap = .empty
    }

    /// Passes on a hunk header that can't be read, and settles what the
    /// lines after it are.
    private mutating func rejectHunkHeader(_ line: RawLine) {
        report(.malformedHunkHeader)
        let isReadByGit = hunkGap == .empty && line.bytes.starts(with: DiffSyntax.plainHunkPrefix)
        unrecognized(line)
        if isReadByGit, let parsed = HunkHeader.parse(line.bytes, cappingStarts: true) {
            // Only a start is too large, which `git apply` takes: the counts
            // still say where the hunk ends.
            openHunk(parsed.header, emitsEvents: false)
        } else if isReadByGit, isInGitFile {
            hunkGap = .rejectedHunk
        } else if hunkGap != .rejectedHunk {
            hunkGap = .leftovers
        }
    }

    /// One line inside a hunk. Each marker must have budget on its own side,
    /// or a malformed hunk could invent lines its counts never promised (a
    /// `+` in a deletion-only hunk); a line the budgets can't absorb ends
    /// the hunk and is read again outside it. A corrupted count that has
    /// room for the next file's header can't swallow it either: a `diff `
    /// line ends the hunk, and so does a plain diff's `---`/`+++` pair (see
    /// `settleHeldPair(before:asItCame:)`). A git diff's files start at a
    /// `diff ` line, so there the pair is content.
    ///
    /// One flat switch on the marker byte (complexity above the lint
    /// threshold): it runs for every content line, and splitting it would
    /// add a call per line on the hottest path.
    mutating func processHunkLine(_ line: RawLine) { // swiftlint:disable:this cyclomatic_complexity
        if heldPair != nil {
            return settleHeldPair(before: line, asItCame: line)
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
            if bytes.starts(with: DiffSyntax.oldSidePrefix), !isInGitFile, !pairCompletesHunk {
                // The next file's header, if the hunk was cut short.
                heldPair = HeldPair(oldSide: line)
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
    /// Before a `@@ -` line, the pair is a plain file's header, as in
    /// `git apply`, and all goes on as if the current hunk and file had
    /// ended before it. Without one, it's what it would be in the current
    /// file; only where nothing but a plain file is expected does the pair
    /// start one by itself, so that a damaged hunk header doesn't hide it.
    ///
    /// The next file may read colour codes differently, so it gets the
    /// `@@ -` line as it came. If only the current file reads the line as
    /// one, the next file is taken for coloured too: rendered without its
    /// codes, the input must read the same. A hunk with lines to spare
    /// keeps the pair then, since it's damaged either way.
    mutating func settleHeldPair(before line: RawLine, asItCame original: RawLine) {
        guard var pair = heldPair.take() else { return }
        if pair.newSide == nil, line.bytes.starts(with: DiffSyntax.newSidePrefix) {
            pair.newSide = line
            pair.isColoured = hasColouredSide
            if hunk.isOpen || isInGitFile || isInCombinedFile || hunkGap == .leftovers {
                heldPair = pair
            } else {
                startPlainFile(oldSide: pair.oldSide, newSide: line, isColoured: pair.isColoured)
            }
            return
        }
        let isNextFilesHunk = isHunkHeader(original, inColouredFile: pair.isColoured)
        let hasLinesToSpare = hunk.isOpen && !hunk.isCombined && (hunk.remainingOld > 1 || hunk.remainingNew > 1)
        let isHunk = isNextFilesHunk || !hasLinesToSpare && line.bytes.starts(with: DiffSyntax.plainHunkPrefix)
        // Events and damage belong to the line they come from, so the
        // number goes back to the pair's lines and forward again.
        lineNumber -= 1
        guard let newSide = pair.newSide, isHunk else {
            release(pair)
            lineNumber += 1
            return dispatch(line)
        }
        startPlainFile(oldSide: pair.oldSide, newSide: newSide, isColoured: pair.isColoured || !isNextFilesHunk)
        processLine(original)
    }

    /// Takes a held pair, or `--- ` line, as what it is in the current file.
    /// Its last line is the current one.
    mutating func release(_ pair: HeldPair) {
        if pair.newSide != nil {
            lineNumber -= 1
        }
        let oldSide = pair.oldSide
        if hunk.isOpen, hunk.isCombined {
            countCombinedLine(oldSide)
        } else if hunk.isOpen {
            emitDeletion(oldSide)
        } else if !continueHeader(oldSide), !continueBinaryPatch(oldSide) {
            unrecognized(oldSide)
        }
        guard let newSide = pair.newSide else { return }
        lineNumber += 1
        // The old side may have ended the hunk.
        dispatch(newSide)
    }

    /// Whether `line` starts a hunk, read as `processLine(_:)` reads it.
    private func isHunkHeader(_ line: RawLine, inColouredFile isColoured: Bool) -> Bool {
        let startsWithCode = line.bytes.first == DiffSyntax.escape
        // Most lines need no search for codes.
        guard startsWithCode || line.bytes.first == DiffSyntax.hunkPrefix.first else { return false }
        let bytes = startsWithCode || isColoured ? Self.removingColourCodes(from: line.bytes) : line.bytes
        return bytes.starts(with: DiffSyntax.plainHunkPrefix)
    }

    /// Whether a `---`/`+++` pair would complete the hunk, as in `git apply`,
    /// so it can't be the next file's header.
    private var pairCompletesHunk: Bool {
        hunk.remainingOld == 1 && hunk.remainingNew == 1 && !hunk.isDamaged && !isInOneSidedFile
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
        guard hunk.emitsEvents else { return passOnIfRejected(line) }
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

    /// Passes on a line of a hunk without events, unless there's no file for
    /// it: the hunk's header was rejected.
    private mutating func passOnIfRejected(_ line: RawLine) {
        guard case .open = file else { return }
        let bytes = line.bytes
        consumer.unrecognizedLine(bytes.span, endsWithCarriageReturn: line.endsWithCarriageReturn)
    }

    /// Takes `marker`, a `\ No newline at end of file` line, if it directly
    /// follows a content line; the event goes out only if that line's did.
    mutating func takeNoNewlineMarker(_ marker: RawLine) -> Bool {
        guard hunk.lastContentLine == lineNumber - 1 else { return false }
        hunk.lastContentLine = -1
        if hunk.emitsEvents {
            consumer.noNewlineAtEndOfFile(endsWithCarriageReturn: marker.endsWithCarriageReturn)
        } else {
            passOnIfRejected(marker)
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
