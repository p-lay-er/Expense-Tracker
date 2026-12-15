import Foundation

nonisolated enum PreFilterDecision: Sendable {
    case candidate
    case reject(reason: String)
}

nonisolated enum MessagePreFilter {
    private static let financialKeywords: [String] = [
        "rs.", "rs ", "inr", "₹",
        "debited", "credited", "spent", "paid", "payment",
        "upi", "vpa", "a/c", "acct", "account", "card",
        "txn", "transaction", "withdrawn", "purchase",
        "refund", "reversed", "reversal", "cashback",
        "emi", "mandate", "autopay",
        "blocked", "unblocked", "unblock", "lien", "revoked",
        "released", "allotment", "allotted", "asba", "ipo", "deducted",
        "neft", "imps", "rtgs", "pos ", "atm", "wallet",
        "sent to", "received from", "received", "deposited", "added to",
        "charged", "amt sent", "billpay", "rrn", "utr", "ref no"
    ]

    private static let otpKeywords: [String] = [
        "otp", "one time password", "one-time password",
        "verification code", "security code", "passcode",
        "do not share", "login code", "cvv"
    ]

    private static let strongCompletedKeywords: [String] = [
        "debited", "spent", "charged", "withdrawn", "amt sent", "refund", "reversed", "credited",
        "has been blocked", "amount blocked", "amt blocked", "funds blocked", "lien marked",
        "has been unblocked", "is unblocked", "amount unblocked", "amt unblocked", "funds released", "allotted"
    ]

    private static let promoKeywords: [String] = [
        "pre-approved", "preapproved", "apply now", "loan offer",
        "cashback offer", "flat 50%", "upto 50%", "win ", "congratulations",
        "click here", "unsubscribe", "credit limit increase", "instant loan"
    ]

    static func evaluate(message: String) -> PreFilterDecision {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else {
            return .reject(reason: "Message too short to be a transaction alert.")
        }

        let lower = trimmed.lowercased()

        // Must contain at least one digit (an amount)
        guard trimmed.rangeOfCharacter(from: .decimalDigits) != nil else {
            return .reject(reason: "No numeric amount found.")
        }

        let hasStrongCompleted = strongCompletedKeywords.contains { lower.contains($0) }
        let hasOtpCue = otpKeywords.contains { lower.contains($0) }
        if hasOtpCue && !hasStrongCompleted {
            return .reject(reason: "Detected OTP or verification code.")
        }

        let hasPromoCue = promoKeywords.contains { lower.contains($0) }
        if hasPromoCue && !hasStrongCompleted {
            return .reject(reason: "Detected promotional or loan offer message.")
        }

        let hasCompactCurrency = lower.range(of: #"(?:rs|inr)\s*[0-9]"#, options: .regularExpression) != nil
        let hasFinancialCue = hasCompactCurrency || financialKeywords.contains { lower.contains($0) }
        guard hasFinancialCue else {
            return .reject(reason: "No INR or banking/UPI transaction keywords found.")
        }

        return .candidate
    }
}
