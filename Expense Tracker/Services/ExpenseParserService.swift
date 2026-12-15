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
        }

        let finalConfidence: ParseConfidence = (extracted.amountINR <= 0 && extracted.isValidTransaction)
            ? .low
            : (resolution.matchedAliasID != nil && extracted.confidence == .low ? .medium : extracted.confidence.domainValue)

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
            accountHint: AccountKeyNormalizer.normalize(extracted.accountHint),
            confidence: finalConfidence,
            confidenceReason: extracted.confidenceReason,
            usedAppleIntelligence: true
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
        let isCredit = lower.contains("credited") || lower.contains("received from") || lower.contains("payment received")
        let isDebit = lower.contains("debited")
            || lower.contains("spent")
            || lower.contains("paid")
            || lower.contains("withdrawn")
            || lower.contains("charged")
            || lower.contains("purchase")
            || lower.contains("amt sent")
            || lower.contains("sent rs")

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

        let kind: TransactionKind
        if looksLikeSelfTransferOrCCBill(message: message) {
            kind = .internalTransfer
        } else if isRefund {
            kind = .refund
        } else if isCredit && !isDebit {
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
            usedAppleIntelligence: false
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
        let pattern = #"(?:a/c|acct|account|card|cc|dc|xx)\s*[xX*\-]*([0-9]{3,4})"#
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
    let categoryName: String?
    let amount: Double?
    let merchant: String?
    let usedAppleIntelligence: Bool
}

@MainActor
enum MessageIngestionCoordinator {
    static func ingest(
        message: String,
        sender: String,
        source: ExpenseSource,
        date: Date = Date(),
        in context: ModelContext,
        recordStats: Bool = true
    ) async -> IngestionOutcomeReport {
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

        // Deduplication check (within 15-minute bucket, same amount + normalized message snippet)
        let messageHash = buildMessageHash(amount: parsed.amount, message: trimmedMessage, date: date)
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

        let approvalStatus: ApprovalStatus = (finalConfidence == .low && matchedRuleID == nil && finalKind != .internalTransfer)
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
            accountHint: AccountKeyNormalizer.normalize(parsed.accountHint),
            categoryName: finalCategory,
            rawMessage: trimmedMessage,
            sender: trimmedSender,
            confidence: finalConfidence,
            confidenceReason: finalReason,
            approvalStatus: approvalStatus,
            source: source,
            matchedRuleID: matchedRuleID,
            messageHash: messageHash
        )

        // Stage 5: Self-transfer / CC bill deduplication & Refund linking
        reconcileLinks(for: expense, in: context)

        context.insert(expense)
        try? context.save()
        WidgetSnapshotStore.refresh(from: context)

        let outcome: AutomationOutcome = expense.isPendingApproval ? .queuedForApproval : .loggedApproved
        if recordStats { AutomationStats.shared.record(outcome: outcome) }

        let detailText: String
        if expense.transactionKind == .internalTransfer {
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
            categoryName: expense.categoryName,
            amount: expense.amount,
            merchant: expense.merchant,
            usedAppleIntelligence: parsed.usedAppleIntelligence
        )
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

    private static func buildMessageHash(amount: Double, message: String, date: Date) -> String {
        let bucket = Int(date.timeIntervalSince1970 / 900)
        let normalized = message.lowercased().filter { $0.isLetter || $0.isNumber }
        let prefix = String(normalized.prefix(40))
        return "\(bucket)|\(String(format: "%.2f", amount))|\(prefix)"
    }
}
