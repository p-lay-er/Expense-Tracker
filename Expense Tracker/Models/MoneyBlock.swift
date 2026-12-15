import Foundation
import SwiftData

nonisolated enum MoneyBlockStatus: String, CaseIterable, Codable, Identifiable, Sendable {
    case blocked
    case unblocked
    case deducted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blocked:
            return "Blocked"
        case .unblocked:
            return "Unblocked"
        case .deducted:
            return "Allotted & Deducted"
        }
    }

    var shortLabel: String {
        switch self {
        case .blocked:
            return "Blocked"
        case .unblocked:
            return "Unblocked"
        case .deducted:
            return "Deducted"
        }
    }

    var sfSymbol: String {
        switch self {
        case .blocked:
            return "lock.fill"
        case .unblocked:
            return "lock.open.fill"
        case .deducted:
            return "checkmark.circle.fill"
        }
    }
}

@Model
final class MoneyBlock {
    var id: UUID = UUID()
    var title: String = ""
    var amount: Double = 0
    var deductedAmount: Double = 0
    var accountHint: String = ""
    var upiVpa: String = ""
    var mandateReference: String = ""
    var statusRaw: String = MoneyBlockStatus.blocked.rawValue
    var blockedAt: Date = Date()
    var resolvedAt: Date?
    var linkedExpenseID: UUID?
    var rawBlockMessage: String = ""
    var rawResolutionMessage: String = ""
    var sender: String = ""
    var sourceRaw: String = ExpenseSource.manual.rawValue
    var messageHash: String = ""
    var notes: String = ""
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        title: String = "",
        amount: Double = 0,
        deductedAmount: Double = 0,
        accountHint: String = "",
        upiVpa: String = "",
        mandateReference: String = "",
        status: MoneyBlockStatus = .blocked,
        blockedAt: Date = Date(),
        resolvedAt: Date? = nil,
        linkedExpenseID: UUID? = nil,
        rawBlockMessage: String = "",
        rawResolutionMessage: String = "",
        sender: String = "",
        source: ExpenseSource = .manual,
        messageHash: String = "",
        notes: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.amount = max(0, amount)
        self.deductedAmount = max(0, deductedAmount)
        self.accountHint = AccountKeyNormalizer.normalize(accountHint)
        self.upiVpa = upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.mandateReference = mandateReference.trimmingCharacters(in: .whitespacesAndNewlines)
        self.statusRaw = status.rawValue
        self.blockedAt = blockedAt
        self.resolvedAt = resolvedAt
        self.linkedExpenseID = linkedExpenseID
        self.rawBlockMessage = rawBlockMessage
        self.rawResolutionMessage = rawResolutionMessage
        self.sender = sender
        self.sourceRaw = source.rawValue
        self.messageHash = messageHash
        self.notes = notes
        self.createdAt = createdAt
    }

    var status: MoneyBlockStatus {
        get { MoneyBlockStatus(rawValue: statusRaw) ?? .blocked }
        set { statusRaw = newValue.rawValue }
    }

    var source: ExpenseSource {
        get { ExpenseSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var isActive: Bool {
        status == .blocked
    }

    /// Amount released back to the bank account (full amount if unblocked, or unallotted remainder on partial allotment).
    var releasedAmount: Double {
        switch status {
        case .blocked:
            return 0
        case .unblocked:
            return amount
        case .deducted:
            return max(0, amount - deductedAmount)
        }
    }

    func resolvedAccountLabel(using aliasLookup: [String: AccountAlias]) -> String {
        let norm = AccountKeyNormalizer.normalize(accountHint)
        guard !norm.isEmpty else { return "Unspecified Account" }
        if let alias = AccountKeyNormalizer.alias(for: norm, in: aliasLookup),
           !alias.displayName.isEmpty {
            return "\(alias.displayName) (\(norm))"
        }
        return norm
    }
}
@MainActor
enum MoneyBlockLifecycle {
    static func markUnblocked(
        _ block: MoneyBlock,
        resolutionMessage: String = "",
        date: Date = Date(),
        in context: ModelContext
    ) {
        block.status = .unblocked
        block.resolvedAt = date
        if !resolutionMessage.isEmpty {
            block.rawResolutionMessage = resolutionMessage
        }
        try? context.save()
        WidgetSnapshotStore.refresh(from: context)
    }

    @discardableResult
    static func markDeducted(
        _ block: MoneyBlock,
        deductedAmount: Double,
        categoryName: String,
        date: Date = Date(),
        resolutionMessage: String = "",
        in context: ModelContext
    ) -> Expense {
        let finalAmount = max(0, min(deductedAmount, block.amount > 0 ? max(block.amount, deductedAmount) : deductedAmount))
        let partialNote: String
        if block.amount > 0 && finalAmount + 0.01 < block.amount {
            let released = max(0, block.amount - finalAmount)
            partialNote = "Partial allotment from \(block.title) block (\(INRFormatter.format(released)) unblocked)."
        } else {
            partialNote = "Deducted against blocked IPO mandate (\(block.title))."
        }

        let expense = Expense(
            amount: finalAmount,
            merchant: block.title.isEmpty ? "IPO Allotment" : block.title,
            rawMerchant: block.title,
            upiVpa: block.upiVpa,
            linkedTransactionID: nil,
            date: date,
            transactionKind: .expense,
            paymentMethod: block.upiVpa.isEmpty ? .bankTransfer : .upi,
            accountHint: AccountKeyNormalizer.normalize(block.accountHint),
            categoryName: categoryName,
            rawMessage: resolutionMessage.isEmpty ? block.rawBlockMessage : resolutionMessage,
            sender: block.sender,
            confidence: .high,
            confidenceReason: partialNote,
            approvalStatus: .approved,
            source: .manual,
            notes: block.mandateReference.isEmpty ? "" : "Mandate Ref: \(block.mandateReference)"
        )
        context.insert(expense)

        block.status = .deducted
        block.deductedAmount = finalAmount
        block.resolvedAt = date
        block.linkedExpenseID = expense.id
        if !resolutionMessage.isEmpty {
            block.rawResolutionMessage = resolutionMessage
        }

        try? context.save()
        WidgetSnapshotStore.refresh(from: context)
        return expense
    }
}

