import Foundation
import SwiftData

nonisolated enum MessageDirection: String, Codable, Sendable {
    case debit
    case credit
    case unknown
}

@Model
final class MessageArrivalRecord {
    var id: UUID = UUID()
    var arrivedAt: Date = Date()
    var upiReference: String = ""
    var amount: Double = 0
    var directionRaw: String = MessageDirection.unknown.rawValue
    var accountHint: String = ""
    var sender: String = ""
    var messageHash: String = ""
    var rawMessage: String = ""
    var linkedExpenseID: UUID? = nil
    var resolvedAsSelfTransfer: Bool = false

    init(
        id: UUID = UUID(),
        arrivedAt: Date = Date(),
        upiReference: String = "",
        amount: Double,
        direction: MessageDirection,
        accountHint: String = "",
        sender: String = "",
        messageHash: String = "",
        rawMessage: String = "",
        linkedExpenseID: UUID? = nil,
        resolvedAsSelfTransfer: Bool = false
    ) {
        self.id = id
        self.arrivedAt = arrivedAt
        self.upiReference = upiReference
        self.amount = amount
        self.directionRaw = direction.rawValue
        self.accountHint = accountHint
        self.sender = sender
        self.messageHash = messageHash
        self.rawMessage = rawMessage
        self.linkedExpenseID = linkedExpenseID
        self.resolvedAsSelfTransfer = resolvedAsSelfTransfer
    }

    var direction: MessageDirection {
        get { MessageDirection(rawValue: directionRaw) ?? .unknown }
        set { directionRaw = newValue.rawValue }
    }
}
