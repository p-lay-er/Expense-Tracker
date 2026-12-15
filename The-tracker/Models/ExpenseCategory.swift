import Foundation
import SwiftData
import SwiftUI

@Model
final class ExpenseCategory {
    var id: UUID
    var name: String
    var sfSymbol: String
    var colorHex: String
    var monthlyBudget: Double
    var sortOrder: Int
    var isSystem: Bool

    init(
        id: UUID = UUID(),
        name: String,
        sfSymbol: String,
        colorHex: String,
        monthlyBudget: Double = 0,
        sortOrder: Int = 0,
        isSystem: Bool = false
    ) {
        self.id = id
        self.name = name
        self.sfSymbol = sfSymbol
        self.colorHex = colorHex
        self.monthlyBudget = monthlyBudget
        self.sortOrder = sortOrder
        self.isSystem = isSystem
    }

    var color: Color {
        Color(hex: colorHex)
    }
}

extension ExpenseCategory {
    static let fallbackCategoryName = "Transfer & Other"

    struct DefaultSeed: Sendable {
        let name: String
        let sfSymbol: String
        let colorHex: String
        let monthlyBudget: Double
        let sortOrder: Int
    }

    static let defaultSeeds: [DefaultSeed] = [
        DefaultSeed(name: "Food & Dining", sfSymbol: "fork.knife", colorHex: "#F97316", monthlyBudget: 8000, sortOrder: 0),
        DefaultSeed(name: "Groceries", sfSymbol: "basket.fill", colorHex: "#22C55E", monthlyBudget: 10000, sortOrder: 1),
        DefaultSeed(name: "Transport & Fuel", sfSymbol: "car.fill", colorHex: "#3B82F6", monthlyBudget: 5000, sortOrder: 2),
        DefaultSeed(name: "Bills & Recharge", sfSymbol: "bolt.fill", colorHex: "#EAB308", monthlyBudget: 6000, sortOrder: 3),
        DefaultSeed(name: "Shopping", sfSymbol: "bag.fill", colorHex: "#EC4899", monthlyBudget: 7000, sortOrder: 4),
        DefaultSeed(name: "Subscriptions", sfSymbol: "repeat.circle.fill", colorHex: "#8B5CF6", monthlyBudget: 2500, sortOrder: 5),
        DefaultSeed(name: "Health & Pharmacy", sfSymbol: "cross.case.fill", colorHex: "#EF4444", monthlyBudget: 3000, sortOrder: 6),
        DefaultSeed(name: "Entertainment", sfSymbol: "ticket.fill", colorHex: "#06B6D4", monthlyBudget: 3000, sortOrder: 7),
        DefaultSeed(name: "Travel", sfSymbol: "airplane", colorHex: "#6366F1", monthlyBudget: 5000, sortOrder: 8),
        DefaultSeed(name: "Transfer & Other", sfSymbol: "arrow.left.arrow.right.circle.fill", colorHex: "#64748B", monthlyBudget: 0, sortOrder: 9)
    ]
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (100, 116, 139)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}
