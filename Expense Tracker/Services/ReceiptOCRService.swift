import Foundation
import FoundationModels
import SwiftData
import UIKit
import Vision

@Generable(description: "Structured INR expense details extracted from OCR text of a payment screenshot or paper receipt.")
nonisolated struct AIReceiptExtraction {
    @Guide(description: "Total final paid or billed INR amount. 0 if no clear amount found.")
    var amountINR: Double

    @Guide(description: "Clean merchant, store, or payee name (e.g., Swiggy, Zepto, Blue Tokai, Uber, Reliance Smart).")
    var merchant: String

    @Guide(description: "Raw UPI VPA/ID if present (e.g., swiggyupi@axb, paytmqr...@paytm), else empty string.")
    var upiVpa: String

    @Guide(description: "Best matching category name from the provided list.")
    var categoryName: String

    @Guide(description: "Transaction type: expense for normal spend/bill, refund for refund/cashback, internalTransfer for self-transfer/CC bill.")
    var transactionKind: AITransactionKind

    @Guide(description: "Payment method (upi, creditCard, debitCard, bankTransfer, wallet, cash, other).")
    var paymentMethod: AIPaymentMethod

    @Guide(description: "Card or account last 4 digits hint (e.g. XX1359) if shown, else empty string.")
    var accountHint: String

    @Guide(description: "Short note such as UPI Ref/UTR number, order ID, or receipt summary.")
    var notes: String
}

nonisolated struct ReceiptParseDraft: Sendable {
    var recognizedText: String
    var amount: Double?
    var merchant: String
    var rawMerchant: String
    var upiVpa: String
    var categoryName: String
    var transactionKind: TransactionKind
    var paymentMethod: PaymentMethod
    var accountHint: String
    var date: Date
    var notes: String
    var usedAppleIntelligence: Bool
}

nonisolated enum ReceiptOCRError: LocalizedError {
    case invalidImage
    case noTextRecognized

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "Could not read image data for OCR."
        case .noTextRecognized:
            return "No readable text was detected in this image."
        }
    }
}

nonisolated enum ReceiptOCRService {
    static func recognizeText(from image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else {
            throw ReceiptOCRError.invalidImage
        }
        let orientation = cgImagePropertyOrientation(for: image.imageOrientation)

        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-IN", "en-US"]

            let handler = VNImageRequestHandler(
                cgImage: cgImage,
                orientation: orientation,
                options: [:]
            )
            try handler.perform([request])

            let lines = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let joined = lines.joined(separator: "\n")
            guard !joined.isEmpty else {
                throw ReceiptOCRError.noTextRecognized
            }
            return joined
        }.value
    }

    @MainActor
    static func parseReceiptImage(_ image: UIImage, in context: ModelContext) async throws -> ReceiptParseDraft {
        let ocrText = try await recognizeText(from: image)
        return await parseReceiptText(ocrText, in: context)
    }

    @MainActor
    static func parseReceiptText(_ text: String, in context: ModelContext) async -> ReceiptParseDraft {
        let catDescriptor = FetchDescriptor<ExpenseCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        let categories = (try? context.fetch(catDescriptor)) ?? []
        let categoryNames = categories.isEmpty ? ExpenseCategory.defaultSeeds.map(\.name) : categories.map(\.name)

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

        return await parseReceiptText(
            text,
            availableCategories: categoryNames,
            merchantAliases: aliasSnapshots
        )
    }

    static func parseReceiptText(
        _ text: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot]
    ) async -> ReceiptParseDraft {
        let categoriesList = availableCategories.isEmpty
            ? ExpenseCategory.defaultSeeds.map(\.name)
            : availableCategories

        if SystemLanguageModel.default.isAvailable {
            do {
                return try await parseWithAppleIntelligence(
                    ocrText: text,
                    availableCategories: categoriesList,
                    merchantAliases: merchantAliases
                )
            } catch {
                return fallbackReceiptParse(
                    ocrText: text,
                    availableCategories: categoriesList,
                    merchantAliases: merchantAliases
                )
            }
        } else {
            return fallbackReceiptParse(
                ocrText: text,
                availableCategories: categoriesList,
                merchantAliases: merchantAliases
            )
        }
    }

    private static func parseWithAppleIntelligence(
        ocrText: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot]
    ) async throws -> ReceiptParseDraft {
        let categoriesString = availableCategories.joined(separator: ", ")
        let instructions = """
        You are an on-device Indian receipt and payment screenshot parser (GPay, PhonePe, Paytm, CRED, BHIM, Amazon Pay, and store bills).
        Extract the total final INR amount paid (ignore subtotal/tax/discount sub-items when a Grand Total or Paid amount is present), merchant/payee name, any UPI VPA, payment method, account/card last-4 hint, and best category from: [\(categoriesString)].
        """
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: "OCR Text:\n\(ocrText)", generating: AIReceiptExtraction.self)
        let extracted = response.content

        let detectedVpa = extracted.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? MerchantAliasResolver.extractUpiVpa(from: ocrText)
            : extracted.upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: extracted.merchant,
            upiVpa: detectedVpa,
            message: ocrText,
            aliases: merchantAliases
        )

        let resolvedAmount: Double? = extracted.amountINR > 0
            ? extracted.amountINR
            : extractBestReceiptAmount(from: ocrText)

        let resolvedCategory = ExpenseParserService.resolveCategoryName(
            resolution.categoryName ?? extracted.categoryName,
            availableCategories: availableCategories
        )

        let accountHint = AccountKeyNormalizer.normalize(
            extracted.accountHint.isEmpty
                ? ExpenseParserService.extractAccountHint(from: ocrText)
                : extracted.accountHint
        )

        return ReceiptParseDraft(
            recognizedText: ocrText,
            amount: resolvedAmount,
            merchant: resolution.merchant,
            rawMerchant: resolution.rawMerchant,
            upiVpa: resolution.upiVpa,
            categoryName: resolvedCategory,
            transactionKind: extracted.transactionKind.domainValue,
            paymentMethod: extracted.paymentMethod.domainValue,
            accountHint: accountHint,
            date: extractReceiptDate(from: ocrText) ?? Date(),
            notes: extracted.notes.trimmingCharacters(in: .whitespacesAndNewlines),
            usedAppleIntelligence: true
        )
    }

    static func fallbackReceiptParse(
        ocrText: String,
        availableCategories: [String],
        merchantAliases: [MerchantAliasSnapshot]
    ) -> ReceiptParseDraft {
        let lower = ocrText.lowercased()
        let vpa = MerchantAliasResolver.extractUpiVpa(from: ocrText)
        let amount = extractBestReceiptAmount(from: ocrText)
        let rawMerchant = extractReceiptMerchant(from: ocrText, vpa: vpa)
        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: rawMerchant,
            upiVpa: vpa,
            message: ocrText,
            aliases: merchantAliases
        )

        let category = resolution.categoryName.map {
            ExpenseParserService.resolveCategoryName($0, availableCategories: availableCategories)
        } ?? ExpenseParserService.fallbackParse(
            message: "Rs \(amount ?? 0) paid to \(resolution.merchant) \(ocrText)",
            sender: "",
            availableCategories: availableCategories,
            merchantAliases: merchantAliases,
            fallbackNote: ""
        ).categoryName

        let kind: TransactionKind
        if ExpenseParserService.looksLikeSelfTransferOrCCBill(message: ocrText) {
            kind = .internalTransfer
        } else if ExpenseParserService.looksLikeRefundOrReversal(message: ocrText) {
            kind = .refund
        } else {
            kind = .expense
        }

        let paymentMethod: PaymentMethod
        if lower.contains("rupay") && (lower.contains("upi") || !vpa.isEmpty) {
            paymentMethod = .creditCard
        } else if lower.contains("upi") || lower.contains("gpay") || lower.contains("phonepe") || lower.contains("paytm") || !vpa.isEmpty {
            paymentMethod = .upi
        } else if lower.contains("credit card") || lower.contains("cred") {
            paymentMethod = .creditCard
        } else if lower.contains("debit card") {
            paymentMethod = .debitCard
        } else if lower.contains("cash") {
            paymentMethod = .cash
        } else {
            paymentMethod = .upi
        }

        let accountHint = ExpenseParserService.extractAccountHint(from: ocrText)
        let utrNote = extractUpiReferenceNote(from: ocrText)

        return ReceiptParseDraft(
            recognizedText: ocrText,
            amount: amount,
            merchant: resolution.merchant,
            rawMerchant: resolution.rawMerchant,
            upiVpa: resolution.upiVpa,
            categoryName: category,
            transactionKind: kind,
            paymentMethod: paymentMethod,
            accountHint: accountHint,
            date: extractReceiptDate(from: ocrText) ?? Date(),
            notes: utrNote,
            usedAppleIntelligence: false
        )
    }

    static func extractBestReceiptAmount(from text: String) -> Double? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 1. Prefer lines containing total/paid keywords
        let priorityCues = ["grand total", "total paid", "amount paid", "paid to", "total", "net payable", "bill total", "paid successfully"]
        for cue in priorityCues {
            for line in lines where line.lowercased().contains(cue) {
                if let val = ExpenseParserService.extractINRAmount(from: line) ?? extractStandaloneNumber(from: line), val > 0 {
                    return val
                }
            }
        }

        // 2. Fallback to any currency-prefixed INR amount in the text
        if let currencyAmount = ExpenseParserService.extractINRAmount(from: text), currencyAmount > 0 {
            return currencyAmount
        }

        // 3. Fallback to standalone ₹-like line (OCR often drops ₹ glyph on GPay hero amount)
        for line in lines {
            let stripped = line.replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = Double(stripped), value > 0, value < 1_000_000 {
                return value
            }
        }

        return nil
    }

    private static func extractStandaloneNumber(from line: String) -> Double? {
        let pattern = #"([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        let matches = regex.matches(in: line, range: range)
        guard let last = matches.last,
              let swiftRange = Range(last.range(at: 1), in: line) else {
            return nil
        }
        let cleaned = line[swiftRange].replacingOccurrences(of: ",", with: "")
        return Double(cleaned)
    }

    private static func extractReceiptMerchant(from text: String, vpa: String) -> String {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            if lower.hasPrefix("paid to ") || lower.hasPrefix("to ") || lower.hasPrefix("merchant:") {
                let cleaned = line
                    .replacingOccurrences(of: "Paid to ", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "To ", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "Merchant:", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
            if lower == "paid to" || lower == "to:" || lower == "paid successfully to", idx + 1 < lines.count {
                return lines[idx + 1]
            }
        }

        if !vpa.isEmpty {
            return vpa
        }

        if let firstReadable = lines.first(where: {
            $0.count >= 3
                && $0.rangeOfCharacter(from: .letters) != nil
                && !$0.lowercased().contains("payment")
                && !$0.lowercased().contains("transaction")
                && !$0.lowercased().contains("completed")
        }) {
            return firstReadable
        }

        return "Unknown Merchant"
    }

    private static func extractUpiReferenceNote(from text: String) -> String {
        let pattern = #"(?:upi\s*(?:ref|transaction\s*id)|utr)\s*[:#\-]?\s*([A-Za-z0-9]{8,24})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return ""
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return ""
        }
        return "Ref: \(text[swiftRange])"
    }

    private static func extractReceiptDate(from text: String) -> Date? {
        let patterns = [
            "dd MMM yyyy", "d MMM yyyy", "dd/MM/yyyy", "dd-MM-yyyy", "yyyy-MM-dd", "dd MMM yy"
        ]
        let lines = text.components(separatedBy: .newlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        for line in lines {
            for format in patterns {
                formatter.dateFormat = format
                if let parsed = formatter.date(from: line.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    return parsed
                }
            }
        }
        return nil
    }

    private static func cgImagePropertyOrientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
