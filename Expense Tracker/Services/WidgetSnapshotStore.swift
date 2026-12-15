import Foundation
import SwiftData
import WidgetKit

struct WidgetSpendSnapshot: Codable, Sendable {
    struct CategorySummary: Codable, Hashable, Sendable {
        let name: String
        let amount: Double
        let sfSymbol: String
        let colorHex: String
    }

    let year: Int
    let month: Int
    let monthLabel: String
    let sinceLabel: String
    let totalSpent: Double
    let expenseCount: Int
    let monthlyBudget: Double
    let topCategories: [CategorySummary]
    let updatedAt: Date
}

@MainActor
enum WidgetSnapshotStore {
    static let appGroupIdentifier = "group.com.laypatel.expense-tracker"
    private static let fileName = "widget-spend-snapshot.json"
    private static let defaultsKey = "widgetSpendSnapshotData"

    static func refresh(from context: ModelContext, reloadTimelines: Bool = true) {
        let calendar = Calendar.current
        let now = Date()
        let components = calendar.dateComponents([.year, .month], from: now)
        let startOfMonth = calendar.dateInterval(of: .month, for: now)?.start
            ?? calendar.date(from: components)
            ?? now

        let expenseDescriptor = FetchDescriptor<Expense>(
            predicate: #Predicate<Expense> { expense in
                expense.date >= startOfMonth
            }
        )
        let categoryDescriptor = FetchDescriptor<ExpenseCategory>()

        let fetchedExpenses = (try? context.fetch(expenseDescriptor)) ?? []
        let categories = (try? context.fetch(categoryDescriptor)) ?? []

        // Use exact Decimal net spend (excludes internalTransfer and nets refunds)
        let summary = SpendingQueryService.monthlySpendSummary(
            expenses: fetchedExpenses,
            categories: categories,
            monthDate: now
        )

        let topCategories = summary.categories
            .prefix(4)
            .map { cat in
                WidgetSpendSnapshot.CategorySummary(
                    name: cat.name,
                    amount: cat.netDouble,
                    sfSymbol: cat.sfSymbol,
                    colorHex: cat.colorHex
                )
            }

        let monthlyBudget = AppGroupDefaults.shared.object(forKey: AppGroupDefaults.monthlyBudgetKey) as? Double ?? 40000
        let monthAbbrev = startOfMonth.formatted(.dateTime.month(.abbreviated))
        let monthWide = startOfMonth.formatted(.dateTime.month(.wide))

        let snapshot = WidgetSpendSnapshot(
            year: components.year ?? 2026,
            month: components.month ?? 1,
            monthLabel: monthWide,
            sinceLabel: "Since 1 \(monthAbbrev)",
            totalSpent: summary.netSpentDouble,
            expenseCount: summary.expenseCount,
            monthlyBudget: monthlyBudget,
            topCategories: topCategories,
            updatedAt: now
        )

        save(snapshot)

        if reloadTimelines {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private static func save(_ snapshot: WidgetSpendSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }

        if let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            let fileURL = containerURL.appendingPathComponent(fileName)
            try? data.write(to: fileURL, options: [.atomic])
        }

        if let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier) {
            sharedDefaults.set(data, forKey: defaultsKey)
        }
    }
}
