import CryptoKit
import Foundation
import FoundationModels
import SwiftData

@Generable(description: "Transaction classification and extraction from an Indian SMS or payment alert in INR.")
nonisolated struct AIExpenseExtraction {
    @Guide(description: "True if the message reports a completed INR financial transaction (spent, debited, paid, withdrawn, charged, UPI transfer, card purchase, refund, self-transfer, credit card bill payment, or credited). Ignore fraud-helpline disclaimers like 'Not U? To Block & Reissue Call...'. False ONLY for OTPs, promo/loan ads, unpaid bill due reminders, or casual chat.")
    var isValidTransaction: Bool

    @Guide(description: "Short reason why the message is or is not a valid completed transaction.")
    var validityReason: String

    @Guide(description: "The type of financial transaction. Use internalTransfer for self-transfers between user's own accounts or paying a credit card bill.")
    var transactionKind: AITransactionKind

    @Guide(description: "Numeric transaction amount in Indian Rupees (INR). 0 if not a valid transaction.")
    var amountINR: Double

    @Guide(description: "Clean, human-readable merchant or payee name (e.g., Zepto, Swiggy, Amazon, Uber, Zomato, Airtel, Rahul Sharma). Simplify gateway/POS codes when obvious (e.g., ZEPTOMA12276812 -> Zepto) or keep the code if unknown.")
    var merchant: String

    @Guide(description: "Raw UPI VPA/ID if present in the message (e.g., swiggyupi@axb, paytmqr28100505@paytm), otherwise empty string.")
    var upiVpa: String

    @Guide(description: "Best matching category name from the provided list of available categories.")
    var categoryName: String

    @Guide(description: "Payment method used for the transaction.")
    var paymentMethod: AIPaymentMethod

    @Guide(description: "Short masked card/account hint if present (e.g., XX1359, XX4821, A/c 1234), otherwise empty string.")
    var accountHint: String

    @Guide(description: "Confidence in category assignment. Use low if merchant is an unfamiliar code, personal P2P transfer with unknown purpose, or ambiguous category. Do NOT set isValidTransaction=false merely because confidence is low.")
    var confidence: AIConfidence

    @Guide(description: "Short note explaining confidence level.")
    var confidenceReason: String
}

@Generable
nonisolated enum AITransactionKind: String, CaseIterable {
    case expense
    case refund
    case income
    case internalTransfer

    var domainValue: TransactionKind {
        switch self {
        case .expense: return .expense
        case .refund: return .refund
        case .income: return .income
        case .internalTransfer: return .internalTransfer
        }
    }
}

@Generable
nonisolated enum AIPaymentMethod: String, CaseIterable {
    case upi
    case creditCard
    case debitCard
    case bankTransfer
    case wallet
    case cash
    case other

    var domainValue: PaymentMethod {
        switch self {
        case .upi: return .upi
        case .creditCard: return .creditCard
        case .debitCard: return .debitCard
        case .bankTransfer: return .bankTransfer
        case .wallet: return .wallet
        case .cash: return .cash
        case .other: return .other
        }
    }
}

@Generable
nonisolated enum AIConfidence: String, CaseIterable {
    case high
    case medium
    case low

    var domainValue: ParseConfidence {
        switch self {
        case .high: return .high
        case .medium: return .medium
        case .low: return .low
        }
    }
}

nonisolated enum MandateActionKind: String, Sendable {
    case none
    case block
    case unblock
    case allotmentDeduction
}

nonisolated struct ParsedMessageResult: Sendable {
    let isValidTransaction: Bool
    let validityReason: String
    let transactionKind: TransactionKind
    let amount: Double
    let merchant: String
    let rawMerchant: String
    let upiVpa: String
    let matchedAliasID: UUID?
    let categoryName: String
    let paymentMethod: PaymentMethod
    let accountHint: String
    let confidence: ParseConfidence
    let confidenceReason: String
    let usedAppleIntelligence: Bool
    let mandateAction: MandateActionKind
    let mandateReference: String
    let upiReference: String

    init(
        isValidTransaction: Bool,
        validityReason: String,
        transactionKind: TransactionKind,
        amount: Double,
        merchant: String,
        rawMerchant: String,
        upiVpa: String,
        matchedAliasID: UUID?,
        categoryName: String,
        paymentMethod: PaymentMethod,
        accountHint: String,
        confidence: ParseConfidence,
        confidenceReason: String,
        usedAppleIntelligence: Bool,
        mandateAction: MandateActionKind = .none,
        mandateReference: String = "",
        upiReference: String = ""
    ) {
        self.isValidTransaction = isValidTransaction
        self.validityReason = validityReason
        self.transactionKind = transactionKind
        self.amount = amount
        self.merchant = merchant
        self.rawMerchant = rawMerchant
        self.upiVpa = upiVpa
        self.matchedAliasID = matchedAliasID
        self.categoryName = categoryName
        self.paymentMethod = paymentMethod
        self.accountHint = accountHint
        self.confidence = confidence
        self.confidenceReason = confidenceReason
        self.usedAppleIntelligence = usedAppleIntelligence
        self.mandateAction = mandateAction
        self.mandateReference = mandateReference
        self.upiReference = upiReference
    }
}

nonisolated enum ExpenseParserService {
    static var isAppleIntelligenceAvailable: Bool {
        SystemLanguageModel.default.isAvailable
    }

    static var availabilityDescription: String {
        switch SystemLanguageModel.default.availability {
        case .available:
            return "Apple Intelligence Ready (On-Device)"
        case .unavailable(let reason):
            return "Unavailable (\(String(describing: reason))) — using fallback parser"
        }
    }

    static func parseMessage(
        _ message: String,
        sender: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot] = []
    ) async -> ParsedMessageResult {
        let categoriesList = availableCategories.isEmpty
            ? ExpenseCategory.defaultSeeds.map(\.name)
            : availableCategories

        if let mandateResult = detectMandateEvent(
            message: message,
            sender: sender,
            availableCategories: categoriesList,
            merchantAliases: merchantAliases
        ) {
            return mandateResult
        }

        if SystemLanguageModel.default.isAvailable {
            do {
                let aiResult = try await parseWithAppleIntelligence(
                    message: message,
                    sender: sender,
                    availableCategories: categoriesList,
                    merchantAliases: merchantAliases
                )

                if !aiResult.isValidTransaction,
                   let rescued = rescueBankAlertIfStrongEvidence(
                       message: message,
                       sender: sender,
                       availableCategories: categoriesList,
                       merchantAliases: merchantAliases,
                       aiRejectionReason: aiResult.validityReason
                   ) {
                    return rescued
                }

                return aiResult
            } catch {
                return fallbackParse(
                    message: message,
                    sender: sender,
                    availableCategories: categoriesList,
                    merchantAliases: merchantAliases,
                    fallbackNote: "Apple Intelligence temporarily unavailable (\(error.localizedDescription)); parsed locally for your review."
                )
            }
        } else {
            return fallbackParse(
                message: message,
                sender: sender,
                availableCategories: categoriesList,
                merchantAliases: merchantAliases,
                fallbackNote: "Apple Intelligence not active; parsed with local fallback for your review."
            )
        }
    }

    private static func parseWithAppleIntelligence(
        message: String,
        sender: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot]
    ) async throws -> ParsedMessageResult {
        let categoriesString = availableCategories.joined(separator: ", ")
        let instructions = """
        You are an on-device Indian personal finance assistant parsing incoming SMS and payment alerts in INR.

        Rules:
        1. Decide whether the message confirms a REAL, COMPLETED financial transaction in INR (spent, debited, paid, withdrawn, charged, UPI transfer, card purchase, refund, reversal, self-transfer, CC bill payment, or credited).
        2. IMPORTANT for Indian bank SMS:
           - Real bank alerts almost always end with security/helpline text such as "Not U? To Block & Reissue Call 1800...", "SMS BLOCK CC...", "If not done by you...", or "Avl Bal/Lmt". Those disclaimers are part of normal bank alerts and DO NOT make it promotional or invalid.
           - Merchant names are often uppercase POS/gateway codes or RuPay-on-UPI VPAs (e.g., ZEPTOMA12276812, RAZORPAY*SWIGGY, swiggyupi@axb, paytmqr281...@paytm). Still mark isValidTransaction = true!
           - Always put any UPI VPA/ID into upiVpa if present.
        3. Use transactionKind = internalTransfer ONLY for explicit self-transfers between user's own accounts or credit card bill payments. Use refund for refunds, reversals, or cashback credits.
        4. Set isValidTransaction = false ONLY for OTPs, promotional/loan offers, unpaid upcoming bill reminders ("bill is due on..."), delivery updates without payment, or casual human chat messages.
        5. Pick the best category from ONLY this list: [\(categoriesString)].
        6. If a spend/debit alert is clearly a real transaction but the merchant or category is ambiguous, set isValidTransaction = true and confidence = low (do NOT reject a real spend).
        """

        let session = LanguageModelSession(instructions: instructions)
        let senderLine = sender.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unknown" : sender
        let prompt = """
        Sender: \(senderLine)
        Message: \(message)
        """

        let response = try await session.respond(to: prompt, generating: AIExpenseExtraction.self)
        let extracted = response.content

        let resolvedVpa = extracted.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? MerchantAliasResolver.extractUpiVpa(from: message)
            : extracted.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: extracted.merchant,
            upiVpa: resolvedVpa,
            message: message,
            aliases: merchantAliases
        )

        let rawCat = resolution.categoryName ?? extracted.categoryName
        let resolvedCategory = resolveCategoryName(rawCat, availableCategories: availableCategories)

        var finalKind = extracted.transactionKind.domainValue
        if finalKind == .expense && looksLikeSelfTransferOrCCBill(message: message) {
            finalKind = .internalTransfer
        } else if finalKind == .income && looksLikeRefundOrReversal(message: message) {
            finalKind = .refund
        } else if finalKind == .expense && inferMessageDirection(message: message, parsedKind: finalKind) == .credit {
            finalKind = looksLikeRefundOrReversal(message: message) ? .refund : .income
        }

        let finalConfidence: ParseConfidence = (extracted.amountINR <= 0 && extracted.isValidTransaction)
            ? .low
            : (resolution.matchedAliasID != nil && extracted.confidence == .low ? .medium : extracted.confidence.domainValue)

        let mandateRef = extractMandateReference(from: message)
        let upiRef = extractUpiReferenceNumber(from: message)
        let normalizedAccount = AccountKeyNormalizer.normalize(extracted.accountHint)
        let resolvedAccountHint = normalizedAccount.isEmpty ? extractAccountHint(from: message) : normalizedAccount

        return ParsedMessageResult(
            isValidTransaction: extracted.isValidTransaction && extracted.amountINR > 0,
            validityReason: extracted.validityReason,
            transactionKind: finalKind,
            amount: max(0, extracted.amountINR),
            merchant: resolution.merchant,
            rawMerchant: resolution.rawMerchant,
            upiVpa: resolution.upiVpa,
            matchedAliasID: resolution.matchedAliasID,
            categoryName: resolvedCategory,
            paymentMethod: extracted.paymentMethod.domainValue,
            accountHint: resolvedAccountHint,
            confidence: finalConfidence,
            confidenceReason: extracted.confidenceReason,
            usedAppleIntelligence: true,
            mandateAction: .none,
            mandateReference: mandateRef,
            upiReference: upiRef
        )
    }

    private static func rescueBankAlertIfStrongEvidence(
        message: String,
        sender: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot],
        aiRejectionReason: String
    ) -> ParsedMessageResult? {
        let lower = message.lowercased()

        let disqualifiers = [
            "otp", "one time password", "one-time password", "verification code",
            "do not share", "cvv", "pre-approved", "preapproved", "instant loan",
            "apply now", "will be debited", "is due on", "due on", "minimum amount due",
            "payment due", "to avoid late"
        ]
        if disqualifiers.contains(where: { lower.contains($0) }) {
            return nil
        }

        let bankStructureCues = [
            "a/c", "acct", "card", "upi", "vpa", "ref", "avl", "lmt", "bal",
            "bank", "neft", "imps", "rtgs", "pos ", "atm", "txn", "wallet", "billpay"
        ]
        let cleanSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeBankHeader = !cleanSender.isEmpty
            && !cleanSender.hasPrefix("+")
            && cleanSender.rangeOfCharacter(from: .letters) != nil
        let hasBankStructure = bankStructureCues.contains { lower.contains($0) } || looksLikeBankHeader
        guard hasBankStructure else {
            return nil
        }

        let fallback = fallbackParse(
            message: message,
            sender: sender,
            availableCategories: availableCategories,
            merchantAliases: merchantAliases,
            fallbackNote: "Detected bank alert locally for your approval (AI initially flagged: \(aiRejectionReason))."
        )
        guard fallback.isValidTransaction, fallback.amount > 0 else {
            return nil
        }
        return fallback
    }

    static func fallbackParse(
        message: String,
        sender: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot] = [],
        fallbackNote: String
    ) -> ParsedMessageResult {
        let lower = message.lowercased()
        let detectedVpa = MerchantAliasResolver.extractUpiVpa(from: message)

        guard let amount = extractINRAmount(from: message), amount > 0 else {
            return ParsedMessageResult(
                isValidTransaction: false,
                validityReason: "Could not find a valid INR amount.",
                transactionKind: .expense,
                amount: 0,
                merchant: "",
                rawMerchant: "",
                upiVpa: detectedVpa,
                matchedAliasID: nil,
                categoryName: ExpenseCategory.fallbackCategoryName,
                paymentMethod: .other,
                accountHint: "",
                confidence: .low,
                confidenceReason: fallbackNote,
                usedAppleIntelligence: false
            )
        }

        let isRefund = looksLikeRefundOrReversal(message: message)
        let isCredit = lower.contains("credited")
            || lower.contains("deposited")
            || lower.contains("added to")
            || lower.contains("payment received")
            || (lower.contains("received") && !lower.contains("not received"))
        let isDebit = lower.contains("debited")
            || lower.contains("spent")
            || lower.contains("paid")
            || lower.contains("withdrawn")
            || lower.contains("charged")
            || lower.contains("purchase")
            || lower.contains("amt sent")
            || lower.contains("sent rs")
            || lower.contains("sent ₹")
            || lower.contains("sent to")

        guard isRefund || isCredit || isDebit else {
            return ParsedMessageResult(
                isValidTransaction: false,
                validityReason: "No debit/credit confirmation keyword found.",
                transactionKind: .expense,
                amount: 0,
                merchant: "",
                rawMerchant: "",
                upiVpa: detectedVpa,
                matchedAliasID: nil,
                categoryName: ExpenseCategory.fallbackCategoryName,
                paymentMethod: .other,
                accountHint: "",
                confidence: .low,
                confidenceReason: fallbackNote,
                usedAppleIntelligence: false
            )
        }

        let inferredDir = inferMessageDirection(message: message, parsedKind: isCredit && !isDebit ? .income : .expense)
        let kind: TransactionKind
        if looksLikeSelfTransferOrCCBill(message: message) {
            kind = .internalTransfer
        } else if isRefund {
            kind = .refund
        } else if inferredDir == .credit {
            kind = .income
        } else {
            kind = .expense
        }

        let paymentMethod: PaymentMethod
        if lower.contains("rupay") && (lower.contains("upi") || !detectedVpa.isEmpty) {
            paymentMethod = .creditCard
        } else if lower.contains("upi") || lower.contains("vpa") || !detectedVpa.isEmpty {
            paymentMethod = .upi
        } else if lower.contains("credit card") || lower.contains("cc ") || lower.contains("pos ") {
            paymentMethod = .creditCard
        } else if lower.contains("debit card") || lower.contains("atm") {
            paymentMethod = .debitCard
        } else if lower.contains("card") {
            paymentMethod = .creditCard
        } else if lower.contains("wallet") || lower.contains("amazon pay") {
            paymentMethod = .wallet
        } else {
            paymentMethod = .bankTransfer
        }

        let rawExtractedMerchant = extractMerchantHint(from: message, sender: sender, detectedVpa: detectedVpa)
        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: rawExtractedMerchant,
            upiVpa: detectedVpa,
            message: message,
            aliases: merchantAliases
        )

        let accountHint = extractAccountHint(from: message)
        let guessedCategory: String
        if let aliasCategory = resolution.categoryName {
            guessedCategory = resolveCategoryName(aliasCategory, availableCategories: availableCategories)
        } else {
            guessedCategory = guessCategoryHeuristic(
                merchant: resolution.merchant,
                message: lower,
                availableCategories: availableCategories
            )
        }

        let confidence: ParseConfidence = resolution.matchedAliasID != nil ? .medium : .low
        let mandateRef = extractMandateReference(from: message)
        let upiRef = extractUpiReferenceNumber(from: message)

        return ParsedMessageResult(
            isValidTransaction: true,
            validityReason: "Matched INR transaction pattern locally.",
            transactionKind: kind,
            amount: amount,
            merchant: resolution.merchant,
            rawMerchant: resolution.rawMerchant,
            upiVpa: resolution.upiVpa,
            matchedAliasID: resolution.matchedAliasID,
            categoryName: guessedCategory,
            paymentMethod: paymentMethod,
            accountHint: accountHint,
            confidence: confidence,
            confidenceReason: fallbackNote,
            usedAppleIntelligence: false,
            mandateAction: .none,
            mandateReference: mandateRef,
            upiReference: upiRef
        )
    }

    static func looksLikeRefundOrReversal(message: String) -> Bool {
        let lower = message.lowercased()
        let cues = ["refund", "reversed", "reversal", "cashback", "credited back", "refunded"]
        return cues.contains { lower.contains($0) }
    }

    static func looksLikeSelfTransferOrCCBill(message: String) -> Bool {
        let lower = message.lowercased()
        let cues = [
            "self transfer", "self-transfer", "own account", "own a/c",
            "credit card bill", "cc bill", "cc payment", "card bill payment",
            "towards your credit card", "received towards your card", "cred club", "billpay"
        ]
        return cues.contains { lower.contains($0) }
    }

    static func resolveCategoryName(_ candidate: String, availableCategories: [String]) -> String {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = availableCategories.first(where: { $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exact
        }
        if let partial = availableCategories.first(where: { $0.localizedCaseInsensitiveContains(trimmed) || trimmed.localizedCaseInsensitiveContains($0) }) {
            return partial
        }
        return availableCategories.first(where: { $0 == ExpenseCategory.fallbackCategoryName }) ?? availableCategories.first ?? ExpenseCategory.fallbackCategoryName
    }

    static func extractINRAmount(from message: String) -> Double? {
        let patterns = [
            #"(?:₹|rs\.?|inr)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#,
            #"([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(message.startIndex..<message.endIndex, in: message)
                if let match = regex.firstMatch(in: message, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: message) {
                    let numericString = message[valueRange].replacingOccurrences(of: ",", with: "")
                    if let value = Double(numericString) {
                        return value
                    }
                }
            }
        }
        return nil
    }

    static func extractMerchantHint(from message: String, sender: String, detectedVpa: String = "") -> String {
        let patterns = [
            #"(?:at|to|towards|info[:\s]+upi\/[a-z0-9]+\/|vpa\s+)\s*([A-Za-z0-9 &._*@\-\/]{2,48})"#,
            #"(?:trf to|paid to|received from|refund from)\s+([A-Za-z0-9 &._*@\-\/]{2,48})"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(message.startIndex..<message.endIndex, in: message)
                if let match = regex.firstMatch(in: message, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: message) {
                    var candidate = String(message[valueRange])
                        .components(separatedBy: CharacterSet(charactersIn: "(\n"))
                        .first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    let tailMarkers = [" on ", " ref ", " avl ", " via ", " from ", " bal ", " utR ", " utr "]
                    for marker in tailMarkers {
                        if let markerRange = candidate.range(of: marker, options: .caseInsensitive) {
                            candidate = String(candidate[..<markerRange.lowerBound])
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }

                    // Strip trailing period if not inside a VPA
                    if candidate.hasSuffix(".") {
                        candidate.removeLast()
                    }
                    candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)

                    if !candidate.isEmpty {
                        return candidate
                    }
                }
            }
        }

        if !detectedVpa.isEmpty {
            return detectedVpa
        }
        let cleanSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanSender.isEmpty ? "Unknown Merchant" : cleanSender
    }

    static func extractAccountHint(from message: String) -> String {
        let pattern = #"\b(?:a/c|acct|account|card|cc|dc|xx)(?:\s*(?:no\.?|number|ending(?:\s+in)?))?\s*(?:[xX*\-]+|[0-9]{2,})?([0-9]{3,4})\b"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let range = NSRange(message.startIndex..<message.endIndex, in: message)
            if let match = regex.firstMatch(in: message, range: range),
               match.numberOfRanges > 1,
               let valueRange = Range(match.range(at: 1), in: message) {
                return "XX\(message[valueRange])"
            }
        }
        return ""
    }

    // MARK: - IPO / Mandate Money Blocking Detection

    static func stripSecurityDisclaimers(from message: String) -> String {
        let markers = [
            "not u?", "not you?", "if not done by you", "if you have not",
            "to block & reissue", "to block and reissue", "sms block",
            "block cc", "block your card", "to block card", "report fraud"
        ]
        var result = message
        for marker in markers {
            if let range = result.range(of: marker, options: .caseInsensitive) {
                result = String(result[..<range.lowerBound])
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func detectMandateEvent(
        message: String,
        sender: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot] = []
    ) -> ParsedMessageResult? {
        let coreText = stripSecurityDisclaimers(from: message)
        let coreLower = coreText.lowercased()

        let otpDisqualifiers = [
            "otp", "one time password", "one-time password",
            "verification code", "security code", "do not share", "cvv"
        ]
        if otpDisqualifiers.contains(where: { coreLower.contains($0) }) {
            return nil
        }

        let promoDisqualifiers = [
            "pre-approved", "preapproved", "instant loan", "apply now", "loan offer"
        ]
        if promoDisqualifiers.contains(where: { coreLower.contains($0) }) {
            return nil
        }

        let futureDebitPhrases = [
            "will be debited", "would be debited", "shall be debited",
            "to be debited", "debited on allotment", "debited upon allotment"
        ]
        var coreWithoutFutureDebit = coreLower
        for phrase in futureDebitPhrases {
            coreWithoutFutureDebit = coreWithoutFutureDebit.replacingOccurrences(of: phrase, with: " ")
        }

        let ipoOrMandateCues = [
            "ipo", "asba", "allotment", "allotted", "mandate", "umn",
            "lien", "bseipo", "nseipo", "ipoupi", "blocked amt", "blocked amount", "blocked funds"
        ]
        let hasIpoOrMandateCue = ipoOrMandateCues.contains { coreLower.contains($0) }

        let debitKeywords = ["debited", "deducted", "executed", "withdrawn", "amt sent", "sent rs"]
        let hasExecutedDebit = debitKeywords.contains { coreWithoutFutureDebit.contains($0) }

        let unblockKeywords = [
            "unblocked", "un-blocked", "unblock",
            "lien released", "lien removed", "lien lifted",
            "hold released", "hold removed",
            "funds released", "amount released", "amt released",
            "has been released", "is released", "is now released", "now released",
            "released to", "released in",
            "mandate revoked", "mandate cancelled", "mandate canceled", "mandate expired",
            "no allotment", "not allotted", "non-allotment"
        ]
        let hasUnblockCue = unblockKeywords.contains { coreLower.contains($0) }

        let cardAccessUnblockCues = ["card is unblocked", "card unblocked", "pin unblocked", "upi id unblocked", "account unblocked for"]
        let isCardAccessUnblock = cardAccessUnblockCues.contains { coreLower.contains($0) }

        let blockCues = [
            "has been blocked", "is blocked", "amount blocked", "amt blocked",
            "funds blocked", "money blocked", "blocked in", "blocked for",
            "blocked towards", "blocked against", "blocked on",
            "lien marked", "marked lien", "lien created", "hold marked", "funds held"
        ]
        let mandateApprovedCues = ["approved", "created", "accepted", "registered", "confirmed"]
        let mandateRejectedCues = ["revoked", "cancelled", "canceled", "rejected", "declined", "failed", "expired"]
        let hasMandateApproval = coreLower.contains("mandate")
            && mandateApprovedCues.contains { coreLower.contains($0) }
            && !mandateRejectedCues.contains { coreLower.contains($0) }
        let hasBlockCue = blockCues.contains { coreLower.contains($0) }
            || (coreLower.contains("blocked") && hasIpoOrMandateCue && !hasUnblockCue && !hasExecutedDebit)
            || (hasMandateApproval && !hasUnblockCue && !hasExecutedDebit)

        let action: MandateActionKind
        if hasExecutedDebit && hasIpoOrMandateCue {
            action = .allotmentDeduction
        } else if hasUnblockCue && !isCardAccessUnblock && (hasIpoOrMandateCue || coreLower.contains("blocked") || coreLower.contains("amount") || coreLower.contains("amt") || coreLower.contains("funds")) {
            action = .unblock
        } else if hasBlockCue {
            action = .block
        } else {
            return nil
        }

        let extractedAmount: Double?
        switch action {
        case .allotmentDeduction:
            extractedAmount = extractAmountNearKeywords(in: coreText, keywords: ["debited", "deducted", "paid"])
                ?? extractINRAmount(from: message)
        case .unblock:
            extractedAmount = extractAmountNearKeywords(in: coreText, keywords: ["unblocked", "released", "revoked", "cancelled", "canceled"])
                ?? extractINRAmount(from: message)
        case .block:
            extractedAmount = extractINRAmount(from: message)
        case .none:
            extractedAmount = nil
        }

        guard let amount = extractedAmount, amount > 0 else {
            return nil
        }

        let detectedVpa = MerchantAliasResolver.extractUpiVpa(from: message)
        let accountHint = extractAccountHint(from: message)
        let mandateRef = extractMandateReference(from: message)
        let rawTitle = extractMandateTitle(from: coreText, sender: sender, detectedVpa: detectedVpa)

        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: rawTitle,
            upiVpa: detectedVpa,
            message: message,
            aliases: merchantAliases
        )
        let displayTitle = (resolution.merchant == "Unknown Merchant" || resolution.merchant.isEmpty)
            ? rawTitle
            : resolution.merchant

        let paymentMethod: PaymentMethod = (coreLower.contains("upi") || !detectedVpa.isEmpty) ? .upi : .bankTransfer

        let preferredCategory: String
        if let inv = availableCategories.first(where: { $0.localizedCaseInsensitiveContains("invest") }) {
            preferredCategory = inv
        } else if let aliasCat = resolution.categoryName {
            preferredCategory = resolveCategoryName(aliasCat, availableCategories: availableCategories)
        } else {
            preferredCategory = resolveCategoryName(ExpenseCategory.fallbackCategoryName, availableCategories: availableCategories)
        }

        switch action {
        case .block:
            return ParsedMessageResult(
                isValidTransaction: true,
                validityReason: "Detected money block / IPO mandate hold.",
                transactionKind: .internalTransfer,
                amount: amount,
                merchant: displayTitle,
                rawMerchant: rawTitle,
                upiVpa: detectedVpa,
                matchedAliasID: resolution.matchedAliasID,
                categoryName: preferredCategory,
                paymentMethod: paymentMethod,
                accountHint: accountHint,
                confidence: .high,
                confidenceReason: "Funds blocked under mandate/IPO (not counted as spend until allotted).",
                usedAppleIntelligence: false,
                mandateAction: .block,
                mandateReference: mandateRef
            )

        case .unblock:
            return ParsedMessageResult(
                isValidTransaction: true,
                validityReason: "Detected unblock / release of blocked mandate funds.",
                transactionKind: .internalTransfer,
                amount: amount,
                merchant: displayTitle,
                rawMerchant: rawTitle,
                upiVpa: detectedVpa,
                matchedAliasID: resolution.matchedAliasID,
                categoryName: preferredCategory,
                paymentMethod: paymentMethod,
                accountHint: accountHint,
                confidence: .high,
                confidenceReason: "Blocked funds unblocked/released (no allotment spend).",
                usedAppleIntelligence: false,
                mandateAction: .unblock,
                mandateReference: mandateRef
            )

        case .allotmentDeduction:
            return ParsedMessageResult(
                isValidTransaction: true,
                validityReason: "Detected IPO allotment deduction from blocked mandate.",
                transactionKind: .expense,
                amount: amount,
                merchant: displayTitle,
                rawMerchant: rawTitle,
                upiVpa: detectedVpa,
                matchedAliasID: resolution.matchedAliasID,
                categoryName: preferredCategory,
                paymentMethod: paymentMethod,
                accountHint: accountHint,
                confidence: .high,
                confidenceReason: "Deducted against IPO/mandate allotment.",
                usedAppleIntelligence: false,
                mandateAction: .allotmentDeduction,
                mandateReference: mandateRef
            )

        case .none:
            return nil
        }
    }

    private static func extractAmountNearKeywords(in text: String, keywords: [String]) -> Double? {
        let lower = text.lowercased()
        for keyword in keywords {
            if let range = lower.range(of: keyword) {
                let start = text.index(range.lowerBound, offsetBy: -55, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 45, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = String(text[start..<end])
                if let amt = extractINRAmount(from: snippet) {
                    return amt
                }
            }
        }
        return nil
    }

    /// Extracts a 12-digit NPCI UPI Reference / RRN / UTR from a bank or payment app alert.
    static func extractUpiReferenceNumber(from message: String) -> String {
        let core = stripSecurityDisclaimers(from: message)
        let anchoredPatterns = [
            #"(?:upi\s*(?:ref(?:\s*no\.?|\s*id)?|rrn|utr|id|txn)?|ref(?:\s*no\.?|\s*id)?|rrn|utr|imps\s*ref)[:#\-\/\s]+([0-9]{12})(?![0-9])"#,
            #"upi[/\-]([0-9]{12})(?![0-9])"#
        ]
        for pattern in anchoredPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(core.startIndex..<core.endIndex, in: core)
                if let match = regex.firstMatch(in: core, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: core) {
                    return String(core[valueRange])
                }
            }
        }

        let standalonePattern = #"(?<![0-9])[0-9]{12}(?![0-9])"#
        if let regex = try? NSRegularExpression(pattern: standalonePattern) {
            let range = NSRange(core.startIndex..<core.endIndex, in: core)
            if let match = regex.firstMatch(in: core, range: range),
               let valueRange = Range(match.range, in: core) {
                return String(core[valueRange])
            }
        }
        return ""
    }

    static func inferMessageDirection(message: String, parsedKind: TransactionKind) -> MessageDirection {
        let lower = stripSecurityDisclaimers(from: message).lowercased()
        let creditCues = ["credited", "deposited", "added to", "payment received", "received"]
        let debitCues = ["debited", "spent", "withdrawn", "charged", "amt sent", "sent to", "sent rs", "sent ₹", "paid "]

        let earliestCredit = creditCues.compactMap { cue -> String.Index? in
            if cue == "received" && lower.contains("not received") { return nil }
            return lower.range(of: cue)?.lowerBound
        }.min()

        let earliestDebit = debitCues.compactMap { lower.range(of: $0)?.lowerBound }.min()

        switch (earliestCredit, earliestDebit) {
        case (.some, .none):
            return .credit
        case (.none, .some):
            return .debit
        case let (.some(creditIdx), .some(debitIdx)):
            return creditIdx < debitIdx ? .credit : .debit
        case (.none, .none):
            switch parsedKind {
            case .income, .refund:
                return .credit
            case .expense:
                return .debit
            case .internalTransfer:
                return .unknown
            }
        }
    }

    static func extractMandateReference(from message: String) -> String {
        let patterns = [
            #"\bUMN[:\s#-]*([A-Za-z0-9]{4,32})\b"#,
            #"\b(?:mandate|appl(?:ication)?|ipo)\s*(?:ref(?:erence)?|id|no\.?|#)[:\s-]*([A-Za-z0-9]{4,28})\b"#,
            #"\b(?:ref(?:erence)?(?:\s*no\.?)?)[:\s#-]*([A-Za-z0-9]{5,24})\b"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(message.startIndex..<message.endIndex, in: message)
                if let match = regex.firstMatch(in: message, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: message) {
                    let candidate = String(message[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.rangeOfCharacter(from: .decimalDigits) != nil {
                        return candidate
                    }
                }
            }
        }
        return ""
    }

    static func extractMandateTitle(from message: String, sender: String, detectedVpa: String = "") -> String {
        let patterns = [
            #"(?:ipo\s+(?:mandate|allotment|application)\s+(?:for|towards|-|:)?\s*)([A-Za-z0-9 &._\-]{2,48})"#,
            #"(?:mandate\s+(?:for|towards)\s+)([A-Za-z0-9 &._*@\-]{2,48})"#,
            #"(?:towards|for)\s+([A-Za-z0-9 &._*@\-]{2,48})"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(message.startIndex..<message.endIndex, in: message)
                if let match = regex.firstMatch(in: message, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: message) {
                    var candidate = String(message[valueRange])
                        .components(separatedBy: CharacterSet(charactersIn: "(\n.;"))
                        .first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    let tailMarkers = [
                        " on ", " ref ", " umn ", " in a/c", " in acct", " from a/c", " to a/c",
                        " is ", " has ", " amt ", " amount ", " via ", " with ", " as "
                    ]
                    for marker in tailMarkers {
                        if let markerRange = candidate.range(of: marker, options: .caseInsensitive) {
                            candidate = String(candidate[..<markerRange.lowerBound])
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }

                    let genericSet: Set<String> = ["ipo", "asba", "asba ipo", "ipo mandate", "ipo allotment", "mandate", "upi mandate", "allotment", "blocked amt", "blocked amount"]
                    if !candidate.isEmpty && !genericSet.contains(candidate.lowercased()) {
                        if message.lowercased().contains("ipo")
                            && !candidate.lowercased().contains("ipo")
                            && !candidate.contains("@") {
                            return "\(candidate) IPO"
                        }
                        return candidate
                    }
                }
            }
        }

        if !detectedVpa.isEmpty {
            let cleaned = MerchantAliasResolver.cleanGatewayMerchantName(detectedVpa, vpa: detectedVpa)
            if !cleaned.isEmpty {
                return message.lowercased().contains("ipo") && !cleaned.lowercased().contains("ipo")
                    ? "\(cleaned) IPO"
                    : cleaned
            }
        }

        if message.lowercased().contains("ipo") {
            return "IPO Mandate"
        }
        let cleanSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanSender.isEmpty ? "Blocked Mandate" : "\(cleanSender) Mandate"
    }

    private static func guessCategoryHeuristic(
        merchant: String,
        message: String,
        availableCategories: [String]
    ) -> String {
        let combined = "\(merchant.lowercased()) \(message)"
        let rules: [(keywords: [String], category: String)] = [
            (["swiggy", "zomato", "starbucks", "cafe", "restaurant", "dominos", "mcdonald", "kfc", "chai", "blue tokai"], "Food & Dining"),
            (["blinkit", "zepto", "instamart", "bigbasket", "dmart", "reliance fresh", "grocery", "supermarket"], "Groceries"),
            (["uber", "ola", "rapido", "metro", "petrol", "diesel", "hpcl", "bpcl", "iocl", "fastag", "fuel"], "Transport & Fuel"),
            (["airtel", "jio", "vi ", "bescom", "electricity", "broadband", "recharge", "gas bill", "water bill"], "Bills & Recharge"),
            (["amazon", "flipkart", "myntra", "ajio", "nykaa", "meesho", "croma"], "Shopping"),
            (["netflix", "spotify", "youtube", "apple", "prime", "hotstar", "icloud"], "Subscriptions"),
            (["apollo", "pharmeasy", "1mg", "hospital", "clinic", "pharmacy", "medical"], "Health & Pharmacy"),
            (["bookmyshow", "pvr", "inox", "movie", "steam", "playstation"], "Entertainment"),
            (["indigo", "irctc", "makemytrip", "goibibo", "air india", "hotel", "flight"], "Travel")
        ]

        for entry in rules {
            if entry.keywords.contains(where: { combined.contains($0) }),
               let matched = availableCategories.first(where: { $0 == entry.category }) {
                return matched
            }
        }
        return availableCategories.first(where: { $0 == ExpenseCategory.fallbackCategoryName }) ?? ExpenseCategory.fallbackCategoryName
    }
}

nonisolated struct IngestionOutcomeReport: Sendable {
    let outcome: AutomationOutcome
    let detail: String
    let expenseID: UUID?
    let moneyBlockID: UUID?
    let categoryName: String?
    let amount: Double?
    let merchant: String?
    let usedAppleIntelligence: Bool

    init(
        outcome: AutomationOutcome,
        detail: String,
        expenseID: UUID?,
        moneyBlockID: UUID? = nil,
        categoryName: String?,
        amount: Double?,
        merchant: String?,
        usedAppleIntelligence: Bool
    ) {
        self.outcome = outcome
        self.detail = detail
        self.expenseID = expenseID
        self.moneyBlockID = moneyBlockID
        self.categoryName = categoryName
        self.amount = amount
        self.merchant = merchant
        self.usedAppleIntelligence = usedAppleIntelligence
    }
}

@MainActor
enum MessageIngestionCoordinator {
    private static let twelveHoursSeconds: TimeInterval = 12 * 3600
    private static let arrivalRetentionSeconds: TimeInterval = 48 * 3600

    private static var isIngesting = false
    private static var pendingWaiters: [CheckedContinuation<Void, Never>] = []

    private static func acquireIngestionSlot() async {
        if !isIngesting {
            isIngesting = true
            return
        }
        await withCheckedContinuation { continuation in
            pendingWaiters.append(continuation)
        }
    }

    private static func releaseIngestionSlot() {
        if pendingWaiters.isEmpty {
            isIngesting = false
        } else {
            let next = pendingWaiters.removeFirst()
            next.resume()
        }
    }

    static func ingest(
        message: String,
        sender: String,
        source: ExpenseSource,
        date: Date = Date(),
        in context: ModelContext,
        recordStats: Bool = true
    ) async -> IngestionOutcomeReport {
        await acquireIngestionSlot()
        defer { releaseIngestionSlot() }

        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)

        // Stage 1: Check explicit Ignore Rules first (even before prefilter)
        if let preRule = RuleEngine.findMatchingRule(
            message: trimmedMessage,
            sender: trimmedSender,
            merchant: nil,
            in: context
        ), preRule.action == .ignore {
            RuleEngine.recordHit(for: preRule, in: context)
            if recordStats { AutomationStats.shared.record(outcome: .ignoredByRule) }
            return IngestionOutcomeReport(
                outcome: .ignoredByRule,
                detail: "Matched ignore rule '\(preRule.name)'.",
                expenseID: nil,
                categoryName: nil,
                amount: nil,
                merchant: nil,
                usedAppleIntelligence: false
            )
        }

        // Stage 2: Fast pre-filter (<1ms)
        switch MessagePreFilter.evaluate(message: trimmedMessage) {
        case .reject(let reason):
            if recordStats { AutomationStats.shared.record(outcome: .ignoredNonTransaction) }
            return IngestionOutcomeReport(
                outcome: .ignoredNonTransaction,
                detail: reason,
                expenseID: nil,
                categoryName: nil,
                amount: nil,
                merchant: nil,
                usedAppleIntelligence: false
            )
        case .candidate:
            break
        }

        let catDescriptor = FetchDescriptor<ExpenseCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        let categories = (try? context.fetch(catDescriptor)) ?? []
        let categoryNames = categories.map(\.name)

        let aliasDescriptor = FetchDescriptor<MerchantAlias>()
        let aliasModels = (try? context.fetch(aliasDescriptor)) ?? []
        let aliasSnapshots = aliasModels.map {
            MerchantAliasSnapshot(
                id: $0.id,
                pattern: $0.pattern,
                normalizedName: $0.normalizedName,
                defaultCategoryName: $0.defaultCategoryName,
                isSeed: $0.isSeed
            )
        }

        // Stage 3: Apple Intelligence + deterministic safety net + MerchantAlias VPA resolution
        let parsed = await ExpenseParserService.parseMessage(
            trimmedMessage,
            sender: trimmedSender,
            availableCategories: categoryNames,
            merchantAliases: aliasSnapshots
        )

        guard parsed.isValidTransaction else {
            if recordStats { AutomationStats.shared.record(outcome: .ignoredNonTransaction) }
            return IngestionOutcomeReport(
                outcome: .ignoredNonTransaction,
                detail: parsed.validityReason,
                expenseID: nil,
                categoryName: nil,
                amount: nil,
                merchant: nil,
                usedAppleIntelligence: parsed.usedAppleIntelligence
            )
        }

        // Stage 4: Check rules again with extracted merchant & VPA
        let matchedRule = RuleEngine.findMatchingRule(
            message: trimmedMessage,
            sender: trimmedSender,
            merchant: parsed.merchant,
            upiVpa: parsed.upiVpa,
            in: context
        )

        if let matchedRule, matchedRule.action == .ignore {
            RuleEngine.recordHit(for: matchedRule, in: context)
            if recordStats { AutomationStats.shared.record(outcome: .ignoredByRule) }
            return IngestionOutcomeReport(
                outcome: .ignoredByRule,
                detail: "Matched ignore rule '\(matchedRule.name)'.",
                expenseID: nil,
                categoryName: nil,
                amount: nil,
                merchant: nil,
                usedAppleIntelligence: parsed.usedAppleIntelligence
            )
        }

        var finalCategory = parsed.categoryName
        var finalMerchant = parsed.merchant
        var finalKind = parsed.transactionKind
        var finalConfidence = parsed.confidence
        var finalReason = parsed.confidenceReason
        var matchedRuleID: UUID?

        if let matchedRule, matchedRule.action == .categorize {
            matchedRuleID = matchedRule.id
            finalCategory = matchedRule.targetCategoryName
            finalKind = matchedRule.targetKind
            if !matchedRule.normalizedMerchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finalMerchant = matchedRule.normalizedMerchant
            }
            if finalConfidence == .low {
                finalConfidence = .high
            }
            finalReason = "Matched saved rule: \(matchedRule.name)"
            RuleEngine.recordHit(for: matchedRule, in: context)
        } else if let aliasID = parsed.matchedAliasID,
                  let matchedAlias = aliasModels.first(where: { $0.id == aliasID }) {
            matchedAlias.hitCount += 1
            matchedAlias.updatedAt = Date()
        }

        // Deduplication & 12-hour UPI reference arrival check
        let upiRef = parsed.upiReference.isEmpty
            ? ExpenseParserService.extractUpiReferenceNumber(from: trimmedMessage)
            : parsed.upiReference
        let messageHash = buildMessageHash(
            amount: parsed.amount,
            message: trimmedMessage,
            upiReference: upiRef,
            date: date
        )

        if parsed.mandateAction == .block {
            return ingestMoneyBlockCreation(
                parsed: parsed,
                finalTitle: finalMerchant,
                trimmedMessage: trimmedMessage,
                trimmedSender: trimmedSender,
                source: source,
                date: date,
                messageHash: messageHash,
                in: context,
                recordStats: recordStats
            )
        }

        if parsed.mandateAction == .unblock {
            return ingestMoneyBlockRelease(
                parsed: parsed,
                finalTitle: finalMerchant,
                trimmedMessage: trimmedMessage,
                trimmedSender: trimmedSender,
                source: source,
                date: date,
                messageHash: messageHash,
                in: context,
                recordStats: recordStats
            )
        }

        let incomingDirection = ExpenseParserService.inferMessageDirection(
            message: trimmedMessage,
            parsedKind: finalKind
        )
        let normalizedAccount = AccountKeyNormalizer.normalize(parsed.accountHint)

        pruneExpiredArrivalRecords(before: date.addingTimeInterval(-arrivalRetentionSeconds), in: context)

        if let arrivalResolution = reconcileRecentArrivalByReference(
            upiReference: upiRef,
            amount: parsed.amount,
            direction: incomingDirection,
            accountHint: normalizedAccount,
            upiVpa: parsed.upiVpa,
            sender: trimmedSender,
            messageHash: messageHash,
            rawMessage: trimmedMessage,
            date: date,
            usedAppleIntelligence: parsed.usedAppleIntelligence,
            finalCategory: finalCategory,
            finalMerchant: finalMerchant,
            in: context,
            recordStats: recordStats
        ) {
            return arrivalResolution
        }

        let existingDescriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> { $0.messageHash == messageHash }
        )
        if let existingCount = try? context.fetchCount(existingDescriptor), existingCount > 0 {
            if recordStats { AutomationStats.shared.record(outcome: .skippedDuplicate) }
            return IngestionOutcomeReport(
                outcome: .skippedDuplicate,
                detail: "Duplicate transaction already logged.",
                expenseID: nil,
                categoryName: finalCategory,
                amount: parsed.amount,
                merchant: finalMerchant,
                usedAppleIntelligence: parsed.usedAppleIntelligence
            )
        }

        let approvalStatus: ApprovalStatus = (finalConfidence == .low && matchedRuleID == nil && finalKind != .internalTransfer && parsed.mandateAction != .allotmentDeduction)
            ? .pendingApproval
            : .approved

        let expense = Expense(
            amount: parsed.amount,
            merchant: finalMerchant,
            rawMerchant: parsed.rawMerchant,
            upiVpa: parsed.upiVpa,
            linkedTransactionID: nil,
            date: date,
            transactionKind: finalKind,
            paymentMethod: parsed.paymentMethod,
            accountHint: normalizedAccount,
            categoryName: finalCategory,
            rawMessage: trimmedMessage,
            sender: trimmedSender,
            confidence: finalConfidence,
            confidenceReason: finalReason,
            approvalStatus: approvalStatus,
            source: source,
            matchedRuleID: matchedRuleID,
            messageHash: messageHash,
            upiReference: upiRef
        )

        // Stage 5: Self-transfer / CC bill deduplication, Refund linking & IPO Mandate Allotment resolution
        reconcileLinks(for: expense, in: context)

        var resolvedBlock: MoneyBlock?
        if expense.transactionKind == .expense {
            resolvedBlock = reconcileMoneyBlockDeduction(
                for: expense,
                mandateReference: parsed.mandateReference,
                explicitAllotment: parsed.mandateAction == .allotmentDeduction,
                trimmedMessage: trimmedMessage,
                date: date,
                in: context
            )
        }

        context.insert(expense)

        let arrivalRecord = MessageArrivalRecord(
            arrivedAt: date,
            upiReference: upiRef,
            amount: expense.amount,
            direction: incomingDirection,
            accountHint: expense.accountHint,
            sender: trimmedSender,
            messageHash: messageHash,
            rawMessage: trimmedMessage,
            linkedExpenseID: expense.id,
            resolvedAsSelfTransfer: false
        )
        context.insert(arrivalRecord)

        try? context.save()
        WidgetSnapshotStore.refresh(from: context)

        let outcome: AutomationOutcome
        if resolvedBlock != nil || parsed.mandateAction == .allotmentDeduction {
            outcome = .moneyBlockDeducted
        } else {
            outcome = expense.isPendingApproval ? .queuedForApproval : .loggedApproved
        }
        if recordStats { AutomationStats.shared.record(outcome: outcome) }

        let detailText: String
        if let resolvedBlock {
            let acctText = resolvedBlock.accountHint.isEmpty ? "" : " from \(resolvedBlock.accountHint)"
            if expense.amount + 0.01 < resolvedBlock.amount {
                let unblockedPart = max(0, resolvedBlock.amount - expense.amount)
                detailText = "Allotted \(INRFormatter.format(expense.amount))\(acctText) for \(resolvedBlock.title) (remaining \(INRFormatter.format(unblockedPart)) unblocked)."
            } else {
                detailText = "Allotted & deducted \(INRFormatter.format(expense.amount))\(acctText) from blocked funds for \(resolvedBlock.title)."
            }
        } else if parsed.mandateAction == .allotmentDeduction {
            detailText = "Logged IPO allotment deduction of \(INRFormatter.format(expense.amount)) for \(expense.merchant) under \(expense.categoryName)."
        } else if expense.transactionKind == .internalTransfer {
            detailText = "Linked internal transfer of \(INRFormatter.format(expense.amount)) (excluded from spend)."
        } else if expense.transactionKind == .refund && expense.linkedTransactionID != nil {
            detailText = "Linked refund of \(INRFormatter.format(expense.amount)) for \(expense.merchant) (\(expense.categoryName))."
        } else if expense.isPendingApproval {
            detailText = "Low confidence (\(expense.confidenceReason)) — added to Needs Approval."
        } else {
            detailText = "Logged \(INRFormatter.format(expense.amount)) at \(expense.merchant) under \(expense.categoryName)."
        }

        return IngestionOutcomeReport(
            outcome: outcome,
            detail: detailText,
            expenseID: expense.id,
            moneyBlockID: resolvedBlock?.id,
            categoryName: expense.categoryName,
            amount: expense.amount,
            merchant: expense.merchant,
            usedAppleIntelligence: parsed.usedAppleIntelligence
        )
    }

    // MARK: - Money Block Lifecycle Ingestion

    private static func ingestMoneyBlockCreation(
        parsed: ParsedMessageResult,
        finalTitle: String,
        trimmedMessage: String,
        trimmedSender: String,
        source: ExpenseSource,
        date: Date,
        messageHash: String,
        in context: ModelContext,
        recordStats: Bool
    ) -> IngestionOutcomeReport {
        let existingDescriptor = FetchDescriptor<MoneyBlock>(
            predicate: #Predicate<MoneyBlock> { $0.messageHash == messageHash }
        )
        if let existingCount = try? context.fetchCount(existingDescriptor), existingCount > 0 {
            if recordStats { AutomationStats.shared.record(outcome: .skippedDuplicate) }
            return IngestionOutcomeReport(
                outcome: .skippedDuplicate,
                detail: "Duplicate money block alert already recorded.",
                expenseID: nil,
                categoryName: nil,
                amount: parsed.amount,
                merchant: finalTitle,
                usedAppleIntelligence: false
            )
        }

        if !parsed.mandateReference.isEmpty {
            let blockedStatus = MoneyBlockStatus.blocked.rawValue
            let ref = parsed.mandateReference
            let activeBlocks = (try? context.fetch(
                FetchDescriptor<MoneyBlock>(predicate: #Predicate<MoneyBlock> { $0.statusRaw == blockedStatus })
            )) ?? []
            if activeBlocks.contains(where: { $0.mandateReference.caseInsensitiveCompare(ref) == .orderedSame }) {
                if recordStats { AutomationStats.shared.record(outcome: .skippedDuplicate) }
                return IngestionOutcomeReport(
                    outcome: .skippedDuplicate,
                    detail: "Active money block for mandate \(ref) is already tracked.",
                    expenseID: nil,
                    categoryName: nil,
                    amount: parsed.amount,
                    merchant: finalTitle,
                    usedAppleIntelligence: false
                )
            }
        }

        let normalizedAccount = AccountKeyNormalizer.normalize(parsed.accountHint)
        let block = MoneyBlock(
            title: finalTitle,
            amount: parsed.amount,
            accountHint: normalizedAccount,
            upiVpa: parsed.upiVpa,
            mandateReference: parsed.mandateReference,
            status: .blocked,
            blockedAt: date,
            rawBlockMessage: trimmedMessage,
            sender: trimmedSender,
            source: source,
            messageHash: messageHash,
            notes: parsed.mandateReference.isEmpty ? "" : "Mandate Ref: \(parsed.mandateReference)"
        )
        context.insert(block)
        try? context.save()
        WidgetSnapshotStore.refresh(from: context)

        if recordStats { AutomationStats.shared.record(outcome: .moneyBlocked) }
        let accountNote = normalizedAccount.isEmpty ? "" : " in \(normalizedAccount)"
        return IngestionOutcomeReport(
            outcome: .moneyBlocked,
            detail: "Blocked \(INRFormatter.format(block.amount))\(accountNote) for \(block.title). Not counted as spend unless allotted.",
            expenseID: nil,
            moneyBlockID: block.id,
            categoryName: nil,
            amount: block.amount,
            merchant: block.title,
            usedAppleIntelligence: false
        )
    }

    private static func ingestMoneyBlockRelease(
        parsed: ParsedMessageResult,
        finalTitle: String,
        trimmedMessage: String,
        trimmedSender: String,
        source: ExpenseSource,
        date: Date,
        messageHash: String,
        in context: ModelContext,
        recordStats: Bool
    ) -> IngestionOutcomeReport {
        let allBlocks = (try? context.fetch(FetchDescriptor<MoneyBlock>())) ?? []
        let alreadyProcessed = allBlocks.contains { block in
            if block.messageHash == messageHash { return true }
            if block.rawResolutionMessage == trimmedMessage,
               let resolvedAt = block.resolvedAt,
               abs(resolvedAt.timeIntervalSince(date)) < 900 {
                return true
            }
            return false
        }
        if alreadyProcessed {
            if recordStats { AutomationStats.shared.record(outcome: .skippedDuplicate) }
            return IngestionOutcomeReport(
                outcome: .skippedDuplicate,
                detail: "Duplicate unblock alert already recorded.",
                expenseID: nil,
                categoryName: nil,
                amount: parsed.amount,
                merchant: finalTitle,
                usedAppleIntelligence: false
            )
        }

        let normalizedAccount = AccountKeyNormalizer.normalize(parsed.accountHint)
        if let matched = findMatchingActiveBlock(
            amount: parsed.amount,
            accountHint: normalizedAccount,
            upiVpa: parsed.upiVpa,
            mandateReference: parsed.mandateReference,
            titleOrMerchant: finalTitle,
            rawMessage: trimmedMessage,
            allowPartialAmount: false,
            requireExplicitIdentifierForPlainDebit: false,
            in: context
        ) {
            matched.status = .unblocked
            matched.resolvedAt = date
            matched.rawResolutionMessage = trimmedMessage
            if matched.accountHint.isEmpty && !normalizedAccount.isEmpty {
                matched.accountHint = normalizedAccount
            }
            try? context.save()
            WidgetSnapshotStore.refresh(from: context)

            if recordStats { AutomationStats.shared.record(outcome: .moneyUnblocked) }
            let acct = matched.accountHint.isEmpty ? normalizedAccount : matched.accountHint
            let acctText = acct.isEmpty ? "" : " in \(acct)"
            return IngestionOutcomeReport(
                outcome: .moneyUnblocked,
                detail: "Unblocked \(INRFormatter.format(matched.amount))\(acctText) for \(matched.title) (no allotment).",
                expenseID: nil,
                moneyBlockID: matched.id,
                categoryName: nil,
                amount: matched.amount,
                merchant: matched.title,
                usedAppleIntelligence: false
            )
        }

        // Record standalone unblock in history even if block happened before app setup
        let standalone = MoneyBlock(
            title: finalTitle,
            amount: parsed.amount,
            accountHint: normalizedAccount,
            upiVpa: parsed.upiVpa,
            mandateReference: parsed.mandateReference,
            status: .unblocked,
            blockedAt: date,
            resolvedAt: date,
            rawBlockMessage: "",
            rawResolutionMessage: trimmedMessage,
            sender: trimmedSender,
            source: source,
            messageHash: messageHash,
            notes: "Unblock alert received without an active tracked block."
        )
        context.insert(standalone)
        try? context.save()
        WidgetSnapshotStore.refresh(from: context)

        if recordStats { AutomationStats.shared.record(outcome: .moneyUnblocked) }
        let acctText = normalizedAccount.isEmpty ? "" : " in \(normalizedAccount)"
        return IngestionOutcomeReport(
            outcome: .moneyUnblocked,
            detail: "Recorded unblock of \(INRFormatter.format(standalone.amount))\(acctText) for \(standalone.title).",
            expenseID: nil,
            moneyBlockID: standalone.id,
            categoryName: nil,
            amount: standalone.amount,
            merchant: standalone.title,
            usedAppleIntelligence: false
        )
    }

    static func reconcileMoneyBlockDeduction(
        for expense: Expense,
        mandateReference: String = "",
        explicitAllotment: Bool = false,
        trimmedMessage: String,
        date: Date = Date(),
        in context: ModelContext
    ) -> MoneyBlock? {
        guard let block = findMatchingActiveBlock(
            amount: expense.amount,
            accountHint: expense.accountHint,
            upiVpa: expense.upiVpa,
            mandateReference: mandateReference,
            titleOrMerchant: expense.merchant,
            rawMessage: trimmedMessage,
            allowPartialAmount: true,
            requireExplicitIdentifierForPlainDebit: !explicitAllotment,
            in: context
        ) else {
            return nil
        }

        block.status = .deducted
        block.deductedAmount = expense.amount
        block.resolvedAt = date
        block.linkedExpenseID = expense.id
        block.rawResolutionMessage = trimmedMessage

        if expense.accountHint.isEmpty && !block.accountHint.isEmpty {
            expense.accountHint = block.accountHint
        } else if block.accountHint.isEmpty && !expense.accountHint.isEmpty {
            block.accountHint = expense.accountHint
        }
        if expense.upiVpa.isEmpty && !block.upiVpa.isEmpty {
            expense.upiVpa = block.upiVpa
        }

        expense.approvalStatus = .approved
        if expense.merchant == "Unknown Merchant" || expense.merchant.isEmpty || expense.merchant == "IPO Mandate" {
            if !block.title.isEmpty {
                expense.merchant = block.title
            }
        }
        if expense.amount + 0.01 < block.amount {
            let unblocked = max(0, block.amount - expense.amount)
            expense.confidenceReason = "Partial allotment from \(block.title) block (\(INRFormatter.format(unblocked)) unblocked)."
        } else {
            expense.confidenceReason = "Deducted against blocked IPO mandate (\(block.title))."
        }

        return block
    }

    static func findMatchingActiveBlock(
        amount: Double,
        accountHint: String,
        upiVpa: String,
        mandateReference: String,
        titleOrMerchant: String,
        rawMessage: String,
        allowPartialAmount: Bool,
        requireExplicitIdentifierForPlainDebit: Bool,
        in context: ModelContext
    ) -> MoneyBlock? {
        let blockedStatus = MoneyBlockStatus.blocked.rawValue
        let descriptor = FetchDescriptor<MoneyBlock>(
            predicate: #Predicate<MoneyBlock> { $0.statusRaw == blockedStatus },
            sortBy: [SortDescriptor(\.blockedAt, order: .reverse)]
        )
        guard let activeBlocks = try? context.fetch(descriptor), !activeBlocks.isEmpty else {
            return nil
        }

        let normAccount = AccountKeyNormalizer.normalize(accountHint)
        let cleanRef = mandateReference.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVpa = upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let haystack = "\(titleOrMerchant) \(rawMessage)".lowercased()

        // 1. Exact Mandate / UMN reference match
        if !cleanRef.isEmpty {
            if let refMatch = activeBlocks.first(where: {
                !$0.mandateReference.isEmpty && $0.mandateReference.caseInsensitiveCompare(cleanRef) == .orderedSame
            }) {
                return refMatch
            }
        }

        // 2. Exact UPI VPA match with compatible amount
        if !cleanVpa.isEmpty {
            if let vpaMatch = activeBlocks.first(where: { block in
                guard !block.upiVpa.isEmpty, block.upiVpa.caseInsensitiveCompare(cleanVpa) == .orderedSame else {
                    return false
                }
                let accountOk = normAccount.isEmpty || block.accountHint.isEmpty || AccountKeyNormalizer.matches(normAccount, block.accountHint)
                let amountOk = allowPartialAmount ? (amount <= block.amount + 0.01) : (abs(amount - block.amount) <= 0.01)
                return accountOk && amountOk
            }) {
                return vpaMatch
            }
        }

        func sharesTitleToken(with block: MoneyBlock) -> Bool {
            let stopWords: Set<String> = ["ipo", "mandate", "ltd", "limited", "india", "asba", "blocked", "allotment", "bank", "upi"]
            let tokens = block.title
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 && !stopWords.contains($0) }
            return tokens.contains { haystack.contains($0) }
        }

        // 3. Same account + exact amount
        if !normAccount.isEmpty {
            let accountExactMatches = activeBlocks.filter { block in
                !block.accountHint.isEmpty
                    && AccountKeyNormalizer.matches(normAccount, block.accountHint)
                    && abs(amount - block.amount) <= 0.01
            }
            if let best = accountExactMatches.first(where: { sharesTitleToken(with: $0) }) {
                return best
            }
            if !requireExplicitIdentifierForPlainDebit, let first = accountExactMatches.first {
                return first
            }
        }

        // 4. Same account + partial amount + title overlap (partial IPO allotment)
        if allowPartialAmount && !normAccount.isEmpty {
            if let partialMatch = activeBlocks.first(where: { block in
                !block.accountHint.isEmpty
                    && AccountKeyNormalizer.matches(normAccount, block.accountHint)
                    && amount <= block.amount + 0.01
                    && sharesTitleToken(with: block)
            }) {
                return partialMatch
            }
        }

        // 5. Fallback for explicit mandate messages missing accountHint
        if !requireExplicitIdentifierForPlainDebit {
            let exactAmountMatches = activeBlocks.filter { abs(amount - $0.amount) <= 0.01 }
            if let titleMatch = exactAmountMatches.first(where: { sharesTitleToken(with: $0) }) {
                return titleMatch
            }
            if exactAmountMatches.count == 1 {
                return exactAmountMatches.first
            }
        }

        return nil
    }

    /// Reconciles cross-account internal transfers (±15 min, equal amount, opposite direction)
    /// and refund/reversal links (last 30 days, matching merchant/VPA/card).
    static func reconcileLinks(for candidate: Expense, in context: ModelContext) {
        if let transferPartner = findInternalTransferPartner(for: candidate, in: context) {
            candidate.linkedTransactionID = transferPartner.id
            candidate.transactionKind = .internalTransfer
            candidate.approvalStatus = .approved
            candidate.categoryName = ExpenseCategory.fallbackCategoryName
            candidate.confidenceReason = "Linked internal transfer / CC bill payment with \(transferPartner.accountHint.isEmpty ? transferPartner.merchant : transferPartner.accountHint)."

            transferPartner.linkedTransactionID = candidate.id
            transferPartner.transactionKind = .internalTransfer
            transferPartner.approvalStatus = .approved
            transferPartner.categoryName = ExpenseCategory.fallbackCategoryName
            if !transferPartner.confidenceReason.localizedCaseInsensitiveContains("internal transfer") {
                transferPartner.confidenceReason = "Linked internal transfer / CC bill payment."
            }
            return
        }

        if candidate.transactionKind == .refund
            || (candidate.transactionKind == .income && ExpenseParserService.looksLikeRefundOrReversal(message: candidate.rawMessage)),
           let originalDebit = findMatchingDebitForRefund(for: candidate, in: context) {
            candidate.transactionKind = .refund
            candidate.linkedTransactionID = originalDebit.id
            candidate.approvalStatus = .approved
            if candidate.categoryName == ExpenseCategory.fallbackCategoryName || candidate.categoryName.isEmpty {
                candidate.categoryName = originalDebit.categoryName
            }
            if candidate.merchant == "Unknown Merchant" || candidate.merchant.isEmpty {
                candidate.merchant = originalDebit.merchant
            }
            if candidate.accountHint.isEmpty {
                candidate.accountHint = originalDebit.accountHint
            }
            let dateText = originalDebit.date.formatted(.dateTime.day().month(.abbreviated))
            candidate.confidenceReason = "Linked refund to \(originalDebit.merchant) (\(dateText))."
        }
    }

    static func findInternalTransferPartner(for candidate: Expense, in context: ModelContext) -> Expense? {
        let minDate = candidate.date.addingTimeInterval(-900)
        let maxDate = candidate.date.addingTimeInterval(900)
        let descriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> {
                $0.date >= minDate && $0.date <= maxDate
            }
        )
        guard let nearby = try? context.fetch(descriptor) else { return nil }

        let candidateIsCreditSide = candidate.transactionKind == .income || candidate.transactionKind == .refund
        let candidateIsDebitSide = candidate.transactionKind == .expense
        let candidateCCBillCue = ExpenseParserService.looksLikeSelfTransferOrCCBill(message: candidate.rawMessage)

        return nearby.first { existing in
            guard existing.id != candidate.id,
                  existing.linkedTransactionID == nil,
                  abs(existing.amount - candidate.amount) <= 0.01 else {
                return false
            }

            if !candidate.upiReference.isEmpty,
               !existing.upiReference.isEmpty,
               candidate.upiReference != existing.upiReference {
                return false
            }

            let existingIsCreditSide = existing.transactionKind == .income || existing.transactionKind == .refund
            let existingIsDebitSide = existing.transactionKind == .expense
            let existingCCBillCue = ExpenseParserService.looksLikeSelfTransferOrCCBill(message: existing.rawMessage)

            let oppositeDirection = (candidateIsCreditSide && existingIsDebitSide)
                || (candidateIsDebitSide && existingIsCreditSide)
                || ((candidate.transactionKind == .internalTransfer || candidateCCBillCue)
                    && (existingIsDebitSide || existingIsCreditSide))
                || ((existing.transactionKind == .internalTransfer || existingCCBillCue)
                    && (candidateIsDebitSide || candidateIsCreditSide))

            guard oppositeDirection else { return false }

            let normA = AccountKeyNormalizer.normalize(candidate.accountHint)
            let normB = AccountKeyNormalizer.normalize(existing.accountHint)
            let differentAccounts = !normA.isEmpty && !normB.isEmpty && !AccountKeyNormalizer.matches(normA, normB)
            let differentPaymentSides = (candidate.paymentMethod == .creditCard) != (existing.paymentMethod == .creditCard)

            return differentAccounts || differentPaymentSides || candidateCCBillCue || existingCCBillCue
        }
    }

    static func findMatchingDebitForRefund(for candidate: Expense, in context: ModelContext) -> Expense? {
        let minDate = candidate.date.addingTimeInterval(-30 * 86400)
        let maxDate = candidate.date.addingTimeInterval(3600)
        let descriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> {
                $0.date >= minDate && $0.date <= maxDate
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        guard let recent = try? context.fetch(descriptor) else { return nil }

        let candidateMerchant = candidate.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateVpa = candidate.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateAccount = candidate.accountHint.trimmingCharacters(in: .whitespacesAndNewlines)

        let debits = recent.filter { existing in
            existing.id != candidate.id
                && existing.transactionKind == .expense
                && !existing.isPendingApproval
                && existing.amount + 0.01 >= candidate.amount
        }

        // Priority 1: Same merchant or VPA + exact amount
        if let exactMerchantMatch = debits.first(where: { existing in
            let sameMerchant = !candidateMerchant.isEmpty
                && candidateMerchant.lowercased() != "unknown merchant"
                && existing.merchant.caseInsensitiveCompare(candidateMerchant) == .orderedSame
            let sameVpa = !candidateVpa.isEmpty
                && existing.upiVpa.caseInsensitiveCompare(candidateVpa) == .orderedSame
            return (sameMerchant || sameVpa) && abs(existing.amount - candidate.amount) <= 0.01
        }) {
            return exactMerchantMatch
        }

        // Priority 2: Same merchant or VPA (partial refund)
        if let merchantMatch = debits.first(where: { existing in
            let sameMerchant = !candidateMerchant.isEmpty
                && candidateMerchant.lowercased() != "unknown merchant"
                && existing.merchant.caseInsensitiveCompare(candidateMerchant) == .orderedSame
            let sameVpa = !candidateVpa.isEmpty
                && existing.upiVpa.caseInsensitiveCompare(candidateVpa) == .orderedSame
            return sameMerchant || sameVpa
        }) {
            return merchantMatch
        }

        // Priority 3: Same card/account last-4 + exact amount within 30 days
        if !candidateAccount.isEmpty,
           let cardExactMatch = debits.first(where: { existing in
               AccountKeyNormalizer.matches(existing.accountHint, candidateAccount)
                   && abs(existing.amount - candidate.amount) <= 0.01
           }) {
            return cardExactMatch
        }

        return nil
    }

    private static func pruneExpiredArrivalRecords(before cutoff: Date, in context: ModelContext) {
        let descriptor = FetchDescriptor<MessageArrivalRecord>(
            predicate: #Predicate<MessageArrivalRecord> { $0.arrivedAt < cutoff }
        )
        if let oldRecords = try? context.fetch(descriptor), !oldRecords.isEmpty {
            for old in oldRecords {
                context.delete(old)
            }
        }
    }

    private static func reconcileRecentArrivalByReference(
        upiReference: String,
        amount: Double,
        direction: MessageDirection,
        accountHint: String,
        upiVpa: String,
        sender: String,
        messageHash: String,
        rawMessage: String,
        date: Date,
        usedAppleIntelligence: Bool,
        finalCategory: String,
        finalMerchant: String,
        in context: ModelContext,
        recordStats: Bool
    ) -> IngestionOutcomeReport? {
        guard !upiReference.isEmpty else { return nil }

        let minArrival = date.addingTimeInterval(-twelveHoursSeconds)
        let maxArrival = date.addingTimeInterval(twelveHoursSeconds)
        let descriptor = FetchDescriptor<MessageArrivalRecord>(
            predicate: #Predicate<MessageArrivalRecord> {
                $0.arrivedAt >= minArrival && $0.arrivedAt <= maxArrival
            },
            sortBy: [SortDescriptor(\.arrivedAt, order: .reverse)]
        )
        let recent = (try? context.fetch(descriptor)) ?? []
        let matches = recent.filter { record in
            record.upiReference == upiReference && abs(record.amount - amount) <= 0.01
        }
        guard !matches.isEmpty else { return nil }

        // 1. Third (or later) alert for a UPI transfer whose opposite debit+credit legs already cancelled out
        if matches.contains(where: { $0.resolvedAsSelfTransfer }) {
            let auditRecord = MessageArrivalRecord(
                arrivedAt: date,
                upiReference: upiReference,
                amount: amount,
                direction: direction,
                accountHint: accountHint,
                sender: sender,
                messageHash: messageHash,
                rawMessage: rawMessage,
                linkedExpenseID: nil,
                resolvedAsSelfTransfer: true
            )
            context.insert(auditRecord)
            try? context.save()
            if recordStats { AutomationStats.shared.record(outcome: .selfTransferCancelled) }
            return IngestionOutcomeReport(
                outcome: .selfTransferCancelled,
                detail: "Self-transfer (UPI Ref \(upiReference)) already excluded.",
                expenseID: nil,
                categoryName: finalCategory,
                amount: amount,
                merchant: finalMerchant,
                usedAppleIntelligence: usedAppleIntelligence
            )
        }

        // 2. Opposite direction (debit vs credit) with same 12-digit UPI ref & amount within 12h -> remove both!
        if direction != .unknown,
           matches.contains(where: { $0.direction != .unknown && $0.direction != direction }) {
            let linkedIDs = Set(matches.compactMap(\.linkedExpenseID))
            if let allExpenses = try? context.fetch(FetchDescriptor<Expense>()) {
                for existing in allExpenses {
                    let matchesLinkedID = linkedIDs.contains(existing.id)
                    let matchesSameRef = !existing.upiReference.isEmpty
                        && existing.upiReference == upiReference
                        && abs(existing.amount - amount) <= 0.01
                    if matchesLinkedID || matchesSameRef {
                        context.delete(existing)
                    }
                }
            }

            for record in matches {
                record.resolvedAsSelfTransfer = true
                record.linkedExpenseID = nil
            }

            let auditRecord = MessageArrivalRecord(
                arrivedAt: date,
                upiReference: upiReference,
                amount: amount,
                direction: direction,
                accountHint: accountHint,
                sender: sender,
                messageHash: messageHash,
                rawMessage: rawMessage,
                linkedExpenseID: nil,
                resolvedAsSelfTransfer: true
            )
            context.insert(auditRecord)
            try? context.save()
            WidgetSnapshotStore.refresh(from: context)

            if recordStats { AutomationStats.shared.record(outcome: .selfTransferCancelled) }
            return IngestionOutcomeReport(
                outcome: .selfTransferCancelled,
                detail: "Self-transfer detected via UPI Ref \(upiReference) (\(INRFormatter.format(amount))) — excluded debit & credit.",
                expenseID: nil,
                categoryName: finalCategory,
                amount: amount,
                merchant: finalMerchant,
                usedAppleIntelligence: usedAppleIntelligence
            )
        }

        // 3. Same direction (e.g. Kotak credit + Groww credit, or GPay debit + HDFC debit) -> duplicate of same leg
        var enrichedExpense = false
        let existingID = matches.compactMap(\.linkedExpenseID).first
        if let existingID,
           let linked = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate<Expense> { $0.id == existingID })))?.first {
            if linked.accountHint.isEmpty && !accountHint.isEmpty {
                linked.accountHint = accountHint
                enrichedExpense = true
            }
            if linked.upiVpa.isEmpty && !upiVpa.isEmpty {
                linked.upiVpa = upiVpa
                enrichedExpense = true
            }
        }

        let auditRecord = MessageArrivalRecord(
            arrivedAt: date,
            upiReference: upiReference,
            amount: amount,
            direction: direction,
            accountHint: accountHint,
            sender: sender,
            messageHash: messageHash,
            rawMessage: rawMessage,
            linkedExpenseID: existingID,
            resolvedAsSelfTransfer: false
        )
        context.insert(auditRecord)
        try? context.save()
        if enrichedExpense {
            WidgetSnapshotStore.refresh(from: context)
        }

        if recordStats { AutomationStats.shared.record(outcome: .skippedDuplicate) }
        return IngestionOutcomeReport(
            outcome: .skippedDuplicate,
            detail: "Duplicate alert for UPI Ref \(upiReference) already logged within 12 hours.",
            expenseID: nil,
            categoryName: finalCategory,
            amount: amount,
            merchant: finalMerchant,
            usedAppleIntelligence: usedAppleIntelligence
        )
    }

    private static func buildMessageHash(
        amount: Double,
        message: String,
        upiReference: String,
        date: Date
    ) -> String {
        let normalized = message.lowercased().filter { $0.isLetter || $0.isNumber }
        let digest = SHA256.hash(data: Data(normalized.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let bucketSeconds: TimeInterval = upiReference.isEmpty ? 60 : 900
        let bucket = Int(date.timeIntervalSince1970 / bucketSeconds)
        return "\(bucket)|\(String(format: "%.2f", amount))|\(upiReference)|\(hex)"
    }
}
