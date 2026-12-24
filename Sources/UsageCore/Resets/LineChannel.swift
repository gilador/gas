import Foundation

public protocol LineChannel: Sendable {
    func send(_ line: String) async throws
    /// The next line, or nil at the deadline or when the child ended.
    func nextLine(before deadline: Date) async -> String?
    func close() async
}
