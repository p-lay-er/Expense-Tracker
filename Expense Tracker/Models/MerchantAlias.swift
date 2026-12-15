import Foundation
import SwiftData

@Model
final class MerchantAlias {
    var id: UUID
    var pattern: String
    var normalizedName: String
    var defaultCategoryName: String
    var hitCount: Int = 0
    var isSeed: Bool = false
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        pattern: String,
        normalizedName: String,
        defaultCategoryName: String = ExpenseCategory.fallbackCategoryName,
        hitCount: Int = 0,
        isSeed: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.normalizedName = normalizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultCategoryName = defaultCategoryName
        self.hitCount = hitCount
        self.isSeed = isSeed
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension MerchantAlias {
    struct DefaultSeed: Sendable {
        let pattern: String
        let normalizedName: String
        let defaultCategoryName: String
    }

    static let defaultSeeds: [DefaultSeed] = [
        DefaultSeed(pattern: "instamart", normalizedName: "Swiggy Instamart", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "swiggy", normalizedName: "Swiggy", defaultCategoryName: "Food & Dining"),
        DefaultSeed(pattern: "zomato", normalizedName: "Zomato", defaultCategoryName: "Food & Dining"),
        DefaultSeed(pattern: "zepto", normalizedName: "Zepto", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "blinkit", normalizedName: "Blinkit", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "grofers", normalizedName: "Blinkit", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "bigbasket", normalizedName: "BigBasket", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "bbnow", normalizedName: "BigBasket Now", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "dmart", normalizedName: "DMart", defaultCategoryName: "Groceries"),
        DefaultSeed(pattern: "starbucks", normalizedName: "Starbucks", defaultCategoryName: "Food & Dining"),
        DefaultSeed(pattern: "dominos", normalizedName: "Domino's", defaultCategoryName: "Food & Dining"),
        DefaultSeed(pattern: "bluetokai", normalizedName: "Blue Tokai", defaultCategoryName: "Food & Dining"),
        DefaultSeed(pattern: "amazon", normalizedName: "Amazon", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "amzn", normalizedName: "Amazon", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "flipkart", normalizedName: "Flipkart", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "myntra", normalizedName: "Myntra", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "nykaa", normalizedName: "Nykaa", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "ajio", normalizedName: "AJIO", defaultCategoryName: "Shopping"),
        DefaultSeed(pattern: "uber", normalizedName: "Uber", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "olacabs", normalizedName: "Ola", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "rapido", normalizedName: "Rapido", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "nammayatri", normalizedName: "Namma Yatri", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "fastag", normalizedName: "FASTag Toll", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "iocl", normalizedName: "IndianOil", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "hpcl", normalizedName: "HP Petrol", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "bpcl", normalizedName: "Bharat Petroleum", defaultCategoryName: "Transport & Fuel"),
        DefaultSeed(pattern: "irctc", normalizedName: "IRCTC", defaultCategoryName: "Travel"),
        DefaultSeed(pattern: "indigo", normalizedName: "IndiGo", defaultCategoryName: "Travel"),
        DefaultSeed(pattern: "makemytrip", normalizedName: "MakeMyTrip", defaultCategoryName: "Travel"),
        DefaultSeed(pattern: "goibibo", normalizedName: "Goibibo", defaultCategoryName: "Travel"),
        DefaultSeed(pattern: "airtel", normalizedName: "Airtel", defaultCategoryName: "Bills & Recharge"),
        DefaultSeed(pattern: "jiopay", normalizedName: "Jio", defaultCategoryName: "Bills & Recharge"),
        DefaultSeed(pattern: "jio", normalizedName: "Jio", defaultCategoryName: "Bills & Recharge"),
        DefaultSeed(pattern: "bescom", normalizedName: "BESCOM Electricity", defaultCategoryName: "Bills & Recharge"),
        DefaultSeed(pattern: "tatapower", normalizedName: "Tata Power", defaultCategoryName: "Bills & Recharge"),
        DefaultSeed(pattern: "bookmyshow", normalizedName: "BookMyShow", defaultCategoryName: "Entertainment"),
        DefaultSeed(pattern: "apollo", normalizedName: "Apollo Pharmacy", defaultCategoryName: "Health & Pharmacy"),
        DefaultSeed(pattern: "pharmeasy", normalizedName: "PharmEasy", defaultCategoryName: "Health & Pharmacy"),
        DefaultSeed(pattern: "1mg", normalizedName: "Tata 1mg", defaultCategoryName: "Health & Pharmacy"),
        DefaultSeed(pattern: "netflix", normalizedName: "Netflix", defaultCategoryName: "Subscriptions"),
        DefaultSeed(pattern: "spotify", normalizedName: "Spotify", defaultCategoryName: "Subscriptions"),
        DefaultSeed(pattern: "credclub", normalizedName: "CRED", defaultCategoryName: "Transfer & Other")
    ]
}

nonisolated struct MerchantAliasSnapshot: Sendable {
    let id: UUID
    let pattern: String
    let normalizedName: String
    let defaultCategoryName: String
    let isSeed: Bool
}

nonisolated struct MerchantResolutionResult: Sendable {
    let merchant: String
    let rawMerchant: String
    let upiVpa: String
    let categoryName: String?
    let matchedAliasID: UUID?
}

nonisolated enum MerchantAliasResolver {
    static func extractUpiVpa(from text: String) -> String {
        let pattern = #"[A-Za-z0-9.\-_]{2,}@[A-Za-z0-9]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "" }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        for match in matches {
            if let swiftRange = Range(match.range, in: text) {
                let candidate = String(text[swiftRange]).lowercased()
                // Filter out obvious email addresses containing TLD dots after @
                if let atIndex = candidate.firstIndex(of: "@") {
                    let handle = candidate[candidate.index(after: atIndex)...]
                    if !handle.contains(".") {
                        return candidate
                    }
                }
            }
        }
        return ""
    }

    static func resolve(
        rawMerchant: String,
        upiVpa: String,
        message: String,
        aliases: [MerchantAliasSnapshot]
    ) -> MerchantResolutionResult {
        let detectedVpa = upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? extractUpiVpa(from: message)
            : upiVpa.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let trimmedRaw = rawMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRaw = trimmedRaw.isEmpty ? detectedVpa : trimmedRaw

        // Sort user-defined aliases first, then longer/more specific patterns first.
        let ordered = aliases.sorted { lhs, rhs in
            if lhs.isSeed != rhs.isSeed {
                return !lhs.isSeed
            }
            if lhs.pattern.count != rhs.pattern.count {
                return lhs.pattern.count > rhs.pattern.count
            }
            return lhs.pattern < rhs.pattern
        }

        let searchableVpa = detectedVpa.lowercased()
        let searchableRaw = effectiveRaw.lowercased()
        let searchableMessage = message.lowercased()

        for alias in ordered {
            let p = alias.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !p.isEmpty else { continue }
            if searchableVpa.contains(p) || searchableRaw.contains(p) || searchableMessage.contains(p) {
                return MerchantResolutionResult(
                    merchant: alias.normalizedName,
                    rawMerchant: effectiveRaw,
                    upiVpa: detectedVpa,
                    categoryName: alias.defaultCategoryName,
                    matchedAliasID: alias.id
                )
            }
        }

        let cleaned = cleanGatewayMerchantName(effectiveRaw, vpa: detectedVpa)
        return MerchantResolutionResult(
            merchant: cleaned.isEmpty ? "Unknown Merchant" : cleaned,
            rawMerchant: effectiveRaw,
            upiVpa: detectedVpa,
            categoryName: nil,
            matchedAliasID: nil
        )
    }

    static func cleanGatewayMerchantName(_ raw: String, vpa: String) -> String {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // If raw is itself a UPI VPA or generic QR handle, try to humanize it sensibly.
        if candidate.isEmpty || candidate.contains("@") {
            let sourceVpa = candidate.contains("@") ? candidate : vpa
            if let atIndex = sourceVpa.firstIndex(of: "@") {
                let prefix = String(sourceVpa[..<atIndex])
                let lowerPrefix = prefix.lowercased()
                if lowerPrefix.hasPrefix("paytmqr") || lowerPrefix.hasPrefix("paytm-") {
                    return "Paytm QR Merchant"
                }
                if lowerPrefix.hasPrefix("bharatpe") {
                    return "BharatPe Merchant"
                }
                if lowerPrefix.hasPrefix("q") && lowerPrefix.dropFirst().allSatisfy(\.isNumber) {
                    return "UPI QR Merchant"
                }
                var stripped = lowerPrefix
                    .replacingOccurrences(of: "upi", with: "")
                    .replacingOccurrences(of: "pay", with: "")
                    .replacingOccurrences(of: ".", with: " ")
                    .replacingOccurrences(of: "_", with: " ")
                    .replacingOccurrences(of: "-", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                stripped = stripped.trimmingCharacters(in: .decimalDigits)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if stripped.count >= 3 {
                    return stripped.capitalized
                }
                return sourceVpa
            }
        }

        // Strip common payment aggregator prefixes like RZP*, RAZORPAY*, PAYU*, UPI/
        let prefixes = ["rzp*", "razorpay*", "payu*", "cashfree*", "upi/", "upi-", "vpa/", "pos "]
        let lower = candidate.lowercased()
        for prefix in prefixes {
            if lower.hasPrefix(prefix) {
                candidate = String(candidate.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        if candidate == candidate.uppercased(), candidate.count > 4 {
            candidate = candidate.capitalized
        }
        return candidate
    }
}
