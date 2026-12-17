import Foundation

nonisolated struct LumoriConnection: Codable, Identifiable, Sendable {

    var id: String

    var userA: String
    var userB: String?

    var createdAt: Date
    var connectedAt: Date?

    var status: String
}
