import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GitDiffKit

struct FixtureError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
