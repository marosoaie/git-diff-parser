import Testing
@testable import GitDiffKit

extension DamageReportTests {
    @Test("severity is error exactly for the reasons that abandon a file")
    func severities() {
        let reasons: [DamageReport.Reason] = [
            .hunkCutShort,
            .missingLineMarker,
            .misplacedNoNewlineMarker,
            .ignoredHeaderValue,
            .malformedHunkHeader,
            .hunkWithoutFile,
            .malformedBinaryPatch,
            .headerTooLarge,
            .tooManyParents,
        ]
        let errors = reasons.filter { DamageReport(reason: $0, lineNumber: 1, file: nil).severity == .error }
        #expect(errors == [.headerTooLarge, .tooManyParents])
        #expect(DamageReport.Severity.info < .error)
    }
}
