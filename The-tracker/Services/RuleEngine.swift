import Foundation
import SwiftData

@MainActor
enum RuleEngine {
    static func findMatchingRule(
        message: String,
        sender: String,
        merchant: String? = nil,
        upiVpa: String? = nil,
        in context: ModelContext
    ) -> MessageRule? {
        let descriptor = FetchDescriptor<MessageRule>(
            sortBy: [
                SortDescriptor(\.priority, order: .reverse),
                SortDescriptor(\.createdAt, order: .reverse)
            ]
        )
        guard let rules = try? context.fetch(descriptor) else {
            return nil
        }

        // Evaluate higher priority first; at equal priority evaluate ignore rules before categorize rules, then newest first.
        let enabledRules = rules
            .filter(\.isEnabled)
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                if lhs.action != rhs.action {
                    return lhs.action == .ignore
                }
                return lhs.createdAt > rhs.createdAt
            }
        let detectedVpa = upiVpa ?? extractUpiVpa(from: message)
        for rule in enabledRules {
            if rule.matches(message: message, sender: sender, merchant: merchant, upiVpa: detectedVpa) {
                return rule
            }
        }
        return nil
    }

    static func recordHit(for rule: MessageRule, in context: ModelContext) {
        rule.hitCount += 1
        try? context.save()
    }

    struct SuggestedRuleDraft: Sendable {
        var name: String
        var matchType: RuleMatchType
        var pattern: String
        var normalizedMerchant: String
        var targetCategoryName: String
        var targetKind: TransactionKind
    }

    static func suggestDraft(from expense: Expense, newCategoryName: String) -> SuggestedRuleDraft {
        let cleanMerchant = expense.merchant.trimmingCharacters(in: .whitespacesAndNewlines)

        let existingVpa = expense.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines)
        let vpa = existingVpa.isEmpty ? extractUpiVpa(from: expense.rawMessage) : existingVpa
        if let vpa, !vpa.isEmpty {
            let pattern = (cleanMerchant.isEmpty || cleanMerchant.lowercased() == "unknown merchant") ? vpa : cleanMerchant
            let matchType: RuleMatchType = (cleanMerchant.isEmpty || cleanMerchant.lowercased() == "unknown merchant")
                ? .upiVpaContains
                : .merchantContains
            return SuggestedRuleDraft(
                name: "\(pattern) -> \(newCategoryName)",
                matchType: matchType,
                pattern: pattern,
                normalizedMerchant: cleanMerchant,
                targetCategoryName: newCategoryName,
                targetKind: expense.transactionKind
            )
        }

        if !cleanMerchant.isEmpty && cleanMerchant.lowercased() != "unknown merchant" {
            return SuggestedRuleDraft(
                name: "\(cleanMerchant) -> \(newCategoryName)",
                matchType: .merchantContains,
                pattern: cleanMerchant,
                normalizedMerchant: cleanMerchant,
                targetCategoryName: newCategoryName,
                targetKind: expense.transactionKind
            )
        }

        let cleanSender = expense.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSender.isEmpty {
            return SuggestedRuleDraft(
                name: "\(cleanSender) -> \(newCategoryName)",
                matchType: .senderEquals,
                pattern: cleanSender,
                normalizedMerchant: cleanMerchant,
                targetCategoryName: newCategoryName,
                targetKind: expense.transactionKind
            )
        }

        let snippet = String(expense.rawMessage.prefix(24)).trimmingCharacters(in: .whitespacesAndNewlines)
        return SuggestedRuleDraft(
            name: "Message rule -> \(newCategoryName)",
            matchType: .messageContains,
            pattern: snippet,
            normalizedMerchant: cleanMerchant,
            targetCategoryName: newCategoryName,
            targetKind: expense.transactionKind
        )
    }

    @discardableResult
    static func applyRuleRetroactively(_ rule: MessageRule, in context: ModelContext) -> Int {
        guard rule.action == .categorize, rule.isEnabled else { return 0 }
        let descriptor = FetchDescriptor<Expense>()
        guard let expenses = try? context.fetch(descriptor) else { return 0 }

        var updatedCount = 0
        for expense in expenses {
            if rule.matches(
                message: expense.rawMessage,
                sender: expense.sender,
                merchant: expense.merchant,
                upiVpa: expense.upiVpa
            ) {
                expense.categoryName = rule.targetCategoryName
                expense.transactionKind = rule.targetKind
                if !rule.normalizedMerchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    expense.merchant = rule.normalizedMerchant
                }
                expense.matchedRuleID = rule.id
                expense.approvalStatus = .approved
                updatedCount += 1
            }
        }
        if updatedCount > 0 {
            try? context.save()
        }
        return updatedCount
    }

    static func extractUpiVpa(from message: String) -> String? {
        let vpa = MerchantAliasResolver.extractUpiVpa(from: message)
        return vpa.isEmpty ? nil : vpa
    }
}
