import Foundation
@testable import GitDiffKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct FixtureError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
