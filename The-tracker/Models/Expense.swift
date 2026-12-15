import Foundation
import SwiftData

nonisolated enum TransactionKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case expense
    case refund
    case income
    case internalTransfer

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .expense:
            return "Expense"
        case .refund:
            return "Refund"
        case .income:
            return "Income"
        case .internalTransfer:
            return "Internal Transfer"
        }
    }
}

nonisolated enum PaymentMethod: String, CaseIterable, Codable, Identifiable, Sendable {
    case upi
    case creditCard
    case debitCard
    case bankTransfer
    case cash
    case wallet
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .upi:
            return "UPI"
        case .creditCard:
            return "Credit Card"
        case .debitCard:
            return "Debit Card"
        case .bankTransfer:
            return "Bank Transfer"
        case .cash:
            return "Cash"
        case .wallet:
            return "Wallet"
        case .other:
            return "Other"
        }
    }

    var sfSymbol: String {
        switch self {
        case .upi:
            return "qrcode"
        case .creditCard:
            return "creditcard.fill"
        case .debitCard:
            return "creditcard"
        case .bankTransfer:
            return "building.columns.fill"
        case .cash:
            return "banknote.fill"
        case .wallet:
            return "wallet.bifold.fill"
        case .other:
            return "indianrupeesign.circle"
        }
    }
}

nonisolated enum ParseConfidence: String, CaseIterable, Codable, Sendable {
    case high
    case medium
    case low

    var displayName: String {
        switch self {
        case .high:
            return "High"
        case .medium:
            return "Medium"
        case .low:
            return "Low"
        }
    }
}

nonisolated enum ApprovalStatus: String, CaseIterable, Codable, Sendable {
    case approved
    case pendingApproval

    var displayName: String {
        switch self {
        case .approved:
            return "Approved"
        case .pendingApproval:
            return "Needs Approval"
        }
    }
}

nonisolated enum ExpenseSource: String, CaseIterable, Codable, Sendable {
    case shortcutAutomation
    case manual
    case pastedMessage
    case shareExtension

    var displayName: String {
        switch self {
        case .shortcutAutomation:
            return "Shortcut Automation"
        case .manual:
            return "Manual Entry"
        case .pastedMessage:
            return "Pasted Message"
        case .shareExtension:
            return "Share Sheet"
        }
    }
}

@Model
final class Expense {
    var id: UUID = UUID()
    var amount: Double = 0
    var merchant: String = ""
    var rawMerchant: String = ""
    var upiVpa: String = ""
    var linkedTransactionID: UUID? = nil
    var date: Date = Date()
    var transactionKindRaw: String = TransactionKind.expense.rawValue
    var paymentMethodRaw: String = PaymentMethod.other.rawValue
    var accountHint: String = ""
    var categoryName: String = ExpenseCategory.fallbackCategoryName
    var rawMessage: String = ""
    var sender: String = ""
    var confidenceRaw: String = ParseConfidence.medium.rawValue
    var confidenceReason: String = ""
    var approvalStatusRaw: String = ApprovalStatus.approved.rawValue
    var sourceRaw: String = ExpenseSource.manual.rawValue
    var matchedRuleID: UUID? = nil
    var messageHash: String = ""
    var upiReference: String = ""
    var notes: String = ""
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        amount: Double,
        merchant: String,
        rawMerchant: String = "",
        upiVpa: String = "",
        linkedTransactionID: UUID? = nil,
        date: Date = Date(),
        transactionKind: TransactionKind = .expense,
        paymentMethod: PaymentMethod = .upi,
        accountHint: String = "",
        categoryName: String = ExpenseCategory.fallbackCategoryName,
        rawMessage: String = "",
        sender: String = "",
        confidence: ParseConfidence = .high,
        confidenceReason: String = "",
        approvalStatus: ApprovalStatus = .approved,
        source: ExpenseSource = .manual,
        matchedRuleID: UUID? = nil,
        messageHash: String = "",
        upiReference: String = "",
        notes: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.amount = amount
        self.merchant = merchant
        self.rawMerchant = rawMerchant
        self.upiVpa = upiVpa
        self.linkedTransactionID = linkedTransactionID
        self.date = date
        self.transactionKindRaw = transactionKind.rawValue
        self.paymentMethodRaw = paymentMethod.rawValue
        self.accountHint = accountHint
        self.categoryName = categoryName
        self.rawMessage = rawMessage
        self.sender = sender
        self.confidenceRaw = confidence.rawValue
        self.confidenceReason = confidenceReason
        self.approvalStatusRaw = approvalStatus.rawValue
        self.sourceRaw = source.rawValue
        self.matchedRuleID = matchedRuleID
        self.messageHash = messageHash
        self.upiReference = upiReference
        self.notes = notes
        self.createdAt = createdAt
    }

    var transactionKind: TransactionKind {
        get { TransactionKind(rawValue: transactionKindRaw) ?? .expense }
        set { transactionKindRaw = newValue.rawValue }
    }

    var paymentMethod: PaymentMethod {
        get { PaymentMethod(rawValue: paymentMethodRaw) ?? .other }
        set { paymentMethodRaw = newValue.rawValue }
    }

    var confidence: ParseConfidence {
        get { ParseConfidence(rawValue: confidenceRaw) ?? .medium }
        set { confidenceRaw = newValue.rawValue }
    }

    var approvalStatus: ApprovalStatus {
        get { ApprovalStatus(rawValue: approvalStatusRaw) ?? .approved }
        set { approvalStatusRaw = newValue.rawValue }
    }

    var source: ExpenseSource {
        get { ExpenseSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var isPendingApproval: Bool {
        approvalStatus == .pendingApproval
    }

    var isInternalTransfer: Bool {
        transactionKind == .internalTransfer
    }
}
