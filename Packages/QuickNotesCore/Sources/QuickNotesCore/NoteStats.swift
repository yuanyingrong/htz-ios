import Foundation

public struct NoteStats: Equatable, Sendable {
    public var today: Int
    public var total: Int

    public init(today: Int = 0, total: Int = 0) {
        self.today = today
        self.total = total
    }
}
