import Foundation
import SwiftData

enum RuleMatchType: String, CaseIterable, Codable, Identifiable, Sendable {
    case merchantContains
    case messageContains
    case senderEquals
    case upiVpaContains

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .merchantContains:
            return "Merchant Contains"
        case .messageContains:
            return "Message Text Contains"
        case .senderEquals:
            return "Sender Matches"
        case .upiVpaContains:
            return "UPI ID Contains"
        }
    }
}

enum RuleAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case categorize
    case ignore

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .categorize:
            return "Assign Category"
        case .ignore:
            return "Ignore (Not a Transaction)"
        }
    }
}

@Model
final class MessageRule {
    var id: UUID = UUID()
    var name: String = ""
    var matchTypeRaw: String = RuleMatchType.messageContains.rawValue
    var pattern: String = ""
    var actionRaw: String = RuleAction.categorize.rawValue
    var normalizedMerchant: String = ""
    var targetCategoryName: String = ExpenseCategory.fallbackCategoryName
    var targetKindRaw: String = TransactionKind.expense.rawValue
    var priority: Int = 10
    var hitCount: Int = 0
    var isEnabled: Bool = true
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        matchType: RuleMatchType = .messageContains,
        pattern: String,
        action: RuleAction = .categorize,
        normalizedMerchant: String = "",
        targetCategoryName: String = ExpenseCategory.fallbackCategoryName,
        targetKind: TransactionKind = .expense,
        priority: Int = 10,
        hitCount: Int = 0,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.matchTypeRaw = matchType.rawValue
        self.pattern = pattern
        self.actionRaw = action.rawValue
        self.normalizedMerchant = normalizedMerchant
        self.targetCategoryName = targetCategoryName
        self.targetKindRaw = targetKind.rawValue
        self.priority = priority
        self.hitCount = hitCount
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    var matchType: RuleMatchType {
        get { RuleMatchType(rawValue: matchTypeRaw) ?? .messageContains }
        set { matchTypeRaw = newValue.rawValue }
    }

    var action: RuleAction {
        get { RuleAction(rawValue: actionRaw) ?? .categorize }
        set { actionRaw = newValue.rawValue }
    }

    var targetKind: TransactionKind {
        get { TransactionKind(rawValue: targetKindRaw) ?? .expense }
        set { targetKindRaw = newValue.rawValue }
    }

    func matches(message: String, sender: String, merchant: String? = nil, upiVpa: String? = nil) -> Bool {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !trimmedPattern.isEmpty else {
            return false
        }

        switch matchType {
        case .merchantContains:
            let merchantMatch = merchant?.localizedCaseInsensitiveContains(trimmedPattern) ?? false
            let messageMatch = message.localizedCaseInsensitiveContains(trimmedPattern)
            return merchantMatch || messageMatch
        case .messageContains:
            return message.localizedCaseInsensitiveContains(trimmedPattern)
        case .senderEquals:
            let cleanSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanSender.isEmpty else { return false }
            return cleanSender.localizedCaseInsensitiveCompare(trimmedPattern) == .orderedSame
                || cleanSender.localizedCaseInsensitiveContains(trimmedPattern)
        case .upiVpaContains:
            let vpaMatch = upiVpa?.localizedCaseInsensitiveContains(trimmedPattern) ?? false
            let messageMatch = message.localizedCaseInsensitiveContains(trimmedPattern)
            let merchantMatch = merchant?.localizedCaseInsensitiveContains(trimmedPattern) ?? false
            return vpaMatch || messageMatch || merchantMatch
        }
    }
}
