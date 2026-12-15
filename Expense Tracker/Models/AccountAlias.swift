import Foundation
import SwiftData

nonisolated enum AccountKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case creditCard
    case debitCard
    case bankAccount
    case upi
    case wallet
    case other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .creditCard:
            return "Credit Card"
        case .debitCard:
            return "Debit Card"
        case .bankAccount:
            return "Bank Account"
        case .upi:
            return "UPI Handle"
        case .wallet:
            return "Wallet"
        case .other:
            return "Account"
        }
    }

    var sfSymbol: String {
        switch self {
        case .creditCard:
            return "creditcard.fill"
        case .debitCard:
            return "creditcard"
        case .bankAccount:
            return "building.columns.fill"
        case .upi:
            return "qrcode"
        case .wallet:
            return "wallet.bifold.fill"
        case .other:
            return "indianrupeesign.circle"
        }
    }
}

nonisolated enum MilestonePeriod: String, CaseIterable, Codable, Identifiable, Sendable {
    case monthly
    case quarterly
    case annual

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .monthly:
            return "Monthly"
        case .quarterly:
            return "Quarterly"
        case .annual:
            return "Annual"
        }
    }
}

@Model
final class AccountAlias {
    var id: UUID
    var accountKey: String
    var displayName: String
    var bankOrIssuer: String
    var kindRaw: String
    var billingCycleStartDay: Int = 1
    var milestoneTargetAmount: Double = 0
    var milestonePeriodRaw: String = MilestonePeriod.monthly.rawValue
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        accountKey: String,
        displayName: String,
        bankOrIssuer: String = "",
        kind: AccountKind = .creditCard,
        billingCycleStartDay: Int = 1,
        milestoneTargetAmount: Double = 0,
        milestonePeriod: MilestonePeriod = .monthly,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.accountKey = AccountKeyNormalizer.normalize(accountKey)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bankOrIssuer = bankOrIssuer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kindRaw = kind.rawValue
        self.billingCycleStartDay = min(max(billingCycleStartDay, 1), 31)
        self.milestoneTargetAmount = max(0, milestoneTargetAmount)
        self.milestonePeriodRaw = milestonePeriod.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: AccountKind {
        get { AccountKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    var milestonePeriod: MilestonePeriod {
        get { MilestonePeriod(rawValue: milestonePeriodRaw) ?? .monthly }
        set { milestonePeriodRaw = newValue.rawValue }
    }
}

nonisolated enum AccountKeyNormalizer {
    static let unassignedKey = "UNASSIGNED"

    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if trimmed.contains("@") {
            return trimmed.lowercased()
        }

        let digitsOnly = String(trimmed.filter(\.isNumber))
        if digitsOnly.count >= 4 {
            let last4 = String(digitsOnly.suffix(4))
            return "XX\(last4)"
        }

        return trimmed.uppercased()
    }

    static func digitsSuffix(of key: String) -> String? {
        let digits = String(key.filter(\.isNumber))
        guard digits.count >= 4 else { return nil }
        return String(digits.suffix(4))
    }

    static func matches(_ lhs: String, _ rhs: String) -> Bool {
        let normL = normalize(lhs)
        let normR = normalize(rhs)
        guard !normL.isEmpty, !normR.isEmpty else { return false }
        if normL.caseInsensitiveCompare(normR) == .orderedSame {
            return true
        }
        if let digitsL = digitsSuffix(of: normL), let digitsR = digitsSuffix(of: normR) {
            return digitsL == digitsR
        }
        return false
    }

    static func aliasDictionary(from aliases: [AccountAlias]) -> [String: AccountAlias] {
        var dict: [String: AccountAlias] = [:]
        for alias in aliases {
            let key = normalize(alias.accountKey).uppercased()
            if !key.isEmpty {
                dict[key] = alias
            }
        }
        return dict
    }

    static func alias(for accountHint: String, in lookup: [String: AccountAlias]) -> AccountAlias? {
        let normalized = normalize(accountHint)
        guard !normalized.isEmpty else { return nil }
        if let exact = lookup[normalized.uppercased()] {
            return exact
        }
        if let suffix = digitsSuffix(of: normalized) {
            return lookup["XX\(suffix)"]
        }
        return nil
    }

    static func inferredKind(for key: String, expenses: [Expense]) -> AccountKind {
        if key.contains("@") {
            return .upi
        }
        let methods = expenses.map(\.paymentMethod)
        if methods.contains(.creditCard) { return .creditCard }
        if methods.contains(.debitCard) { return .debitCard }
        if methods.contains(.bankTransfer) { return .bankAccount }
        if methods.contains(.upi) { return .bankAccount }
        if methods.contains(.wallet) { return .wallet }
        return .other
    }

    static func inferredBankOrIssuer(from expenses: [Expense]) -> String {
        let senders = expenses.map { $0.sender.uppercased() }
        let messages = expenses.map { $0.rawMessage.uppercased() }
        let combined = senders + messages

        let knownBanks: [(needle: String, name: String)] = [
            ("HDFC", "HDFC"),
            ("ICICI", "ICICI"),
            ("SBI", "SBI"),
            ("AXIS", "Axis"),
            ("KOTAK", "Kotak"),
            ("IDFC", "IDFC First"),
            ("INDUS", "IndusInd"),
            ("AMEX", "Amex"),
            ("RBL", "RBL"),
            ("YESBNK", "Yes Bank"),
            ("YES BANK", "Yes Bank"),
            ("PNB", "PNB"),
            ("BOB", "Bank of Baroda"),
            ("CANARA", "Canara"),
            ("FEDERAL", "Federal Bank"),
            ("AU", "AU Bank"),
            ("PAYTM", "Paytm"),
            ("ONECARD", "OneCard"),
            ("SCAPIA", "Scapia")
        ]

        for entry in knownBanks {
            if combined.contains(where: { $0.contains(entry.needle) }) {
                return entry.name
            }
        }
        return ""
    }
}
