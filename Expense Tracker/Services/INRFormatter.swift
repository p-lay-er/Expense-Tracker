import Foundation

nonisolated enum INRFormatter {
    private static let indianLocale = Locale(identifier: "en_IN")

    static func format(_ amount: Double, showDecimalsIfWhole: Bool = false) -> String {
        let formatter = NumberFormatter()
        formatter.locale = indianLocale
        formatter.numberStyle = .currency
        formatter.currencyCode = "INR"
        formatter.currencySymbol = "₹"

        let isWhole = abs(amount.rounded() - amount) < 0.005
        if isWhole && !showDecimalsIfWhole {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
        } else {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
        }

        return formatter.string(from: NSNumber(value: amount)) ?? "₹\(Int(amount.rounded()))"
    }

    static func formatDecimal(_ amount: Decimal, showDecimalsIfWhole: Bool = false) -> String {
        let doubleValue = NSDecimalNumber(decimal: amount).doubleValue
        let formatter = NumberFormatter()
        formatter.locale = indianLocale
        formatter.numberStyle = .currency
        formatter.currencyCode = "INR"
        formatter.currencySymbol = "₹"

        let isWhole = abs(doubleValue.rounded() - doubleValue) < 0.005
        if isWhole && !showDecimalsIfWhole {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
        } else {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
        }

        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? format(doubleValue, showDecimalsIfWhole: showDecimalsIfWhole)
    }

    static func formatSigned(_ amount: Double, kind: TransactionKind) -> String {
        let base = format(amount)
        switch kind {
        case .expense:
            return base
        case .refund, .income:
            return "+\(base)"
        case .internalTransfer:
            return "⇄ \(base)"
        }
    }
}
