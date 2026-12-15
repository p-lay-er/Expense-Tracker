import Foundation
import SwiftUI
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

enum WidgetINRFormatter {
    private static let indianLocale = Locale(identifier: "en_IN")

    static func format(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = indianLocale
        formatter.numberStyle = .currency
        formatter.currencyCode = "INR"
        formatter.currencySymbol = "₹"

        let isWhole = abs(amount.rounded() - amount) < 0.005
        if isWhole {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
        } else {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
        }

        return formatter.string(from: NSNumber(value: amount)) ?? "₹\(Int(amount.rounded()))"
    }
}

extension Color {
    init(widgetHex: String) {
        let cleaned = widgetHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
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

enum WidgetSnapshotReader {
    static let appGroupIdentifier = "group.com.laypatel.expense-tracker"
    private static let fileName = "widget-spend-snapshot.json"
    private static let defaultsKey = "widgetSpendSnapshotData"

    static func loadCurrentMonthSnapshot(at referenceDate: Date = Date()) -> WidgetSpendSnapshot {
        let calendar = Calendar.current
        let comps = calendar.dateComponents([.year, .month], from: referenceDate)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let startOfMonth = calendar.dateInterval(of: .month, for: referenceDate)?.start ?? referenceDate
        let monthAbbrev = startOfMonth.formatted(.dateTime.month(.abbreviated))
        let monthWide = startOfMonth.formatted(.dateTime.month(.wide))

        if let stored = readStoredSnapshot(),
           stored.year == year,
           stored.month == month {
            return stored
        }

        let storedBudget = UserDefaults(suiteName: appGroupIdentifier)?.object(forKey: "monthlyOverallBudget") as? Double
        return WidgetSpendSnapshot(
            year: year,
            month: month,
            monthLabel: monthWide,
            sinceLabel: "Since 1 \(monthAbbrev)",
            totalSpent: 0,
            expenseCount: 0,
            monthlyBudget: storedBudget ?? 40000,
            topCategories: [],
            updatedAt: referenceDate
        )
    }

    static func samplePreviewSnapshot(at referenceDate: Date = Date()) -> WidgetSpendSnapshot {
        let calendar = Calendar.current
        let comps = calendar.dateComponents([.year, .month], from: referenceDate)
        let startOfMonth = calendar.dateInterval(of: .month, for: referenceDate)?.start ?? referenceDate
        let monthAbbrev = startOfMonth.formatted(.dateTime.month(.abbreviated))
        let monthWide = startOfMonth.formatted(.dateTime.month(.wide))

        return WidgetSpendSnapshot(
            year: comps.year ?? 2026,
            month: comps.month ?? 1,
            monthLabel: monthWide,
            sinceLabel: "Since 1 \(monthAbbrev)",
            totalSpent: 14580,
            expenseCount: 16,
            monthlyBudget: 40000,
            topCategories: [
                .init(name: "Food & Dining", amount: 5420, sfSymbol: "fork.knife", colorHex: "#F97316"),
                .init(name: "Groceries", amount: 4160, sfSymbol: "basket.fill", colorHex: "#22C55E"),
                .init(name: "Transport & Fuel", amount: 2890, sfSymbol: "car.fill", colorHex: "#3B82F6"),
                .init(name: "Shopping", amount: 2110, sfSymbol: "bag.fill", colorHex: "#EC4899")
            ],
            updatedAt: referenceDate
        )
    }

    private static func readStoredSnapshot() -> WidgetSpendSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            let fileURL = containerURL.appendingPathComponent(fileName)
            if let data = try? Data(contentsOf: fileURL),
               let decoded = try? decoder.decode(WidgetSpendSnapshot.self, from: data) {
                return decoded
            }
        }

        if let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier),
           let data = sharedDefaults.data(forKey: defaultsKey),
           let decoded = try? decoder.decode(WidgetSpendSnapshot.self, from: data) {
            return decoded
        }

        return nil
    }
}

struct MonthlySpendEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSpendSnapshot
}

struct MonthlySpendTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> MonthlySpendEntry {
        MonthlySpendEntry(date: Date(), snapshot: WidgetSnapshotReader.samplePreviewSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (MonthlySpendEntry) -> Void) {
        let now = Date()
        let snapshot = context.isPreview
            ? WidgetSnapshotReader.loadCurrentMonthSnapshot(at: now)
            : WidgetSnapshotReader.loadCurrentMonthSnapshot(at: now)
        let resolved = (context.isPreview && snapshot.totalSpent == 0 && snapshot.expenseCount == 0)
            ? WidgetSnapshotReader.samplePreviewSnapshot(at: now)
            : snapshot
        completion(MonthlySpendEntry(date: now, snapshot: resolved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MonthlySpendEntry>) -> Void) {
        let calendar = Calendar.current
        let now = Date()
        let currentEntry = MonthlySpendEntry(
            date: now,
            snapshot: WidgetSnapshotReader.loadCurrentMonthSnapshot(at: now)
        )

        var entries = [currentEntry]

        if let currentMonthInterval = calendar.dateInterval(of: .month, for: now) {
            let nextMonthStart = currentMonthInterval.end.addingTimeInterval(1)
            entries.append(
                MonthlySpendEntry(
                    date: nextMonthStart,
                    snapshot: WidgetSnapshotReader.loadCurrentMonthSnapshot(at: nextMonthStart)
                )
            )
        }

        let nextHourlyRefresh = calendar.date(byAdding: .hour, value: 1, to: now) ?? now.addingTimeInterval(3600)
        let timeline = Timeline(entries: entries, policy: .after(nextHourlyRefresh))
        completion(timeline)
    }
}
