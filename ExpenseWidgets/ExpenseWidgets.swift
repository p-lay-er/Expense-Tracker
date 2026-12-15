import SwiftUI
import WidgetKit

// MARK: - 1. Small (1x1) Widget — Total Spend from Last 1st

struct MonthlySpendSmallWidget: Widget {
    let kind = "MonthlySpendSmallWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonthlySpendTimelineProvider()) { entry in
            MonthlySpendSmallView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Monthly Spend")
        .description("Shows your net INR spend starting from the 1st of the current month.")
        .supportedFamilies([.systemSmall])
    }
}

private struct MonthlySpendSmallView: View {
    let entry: MonthlySpendEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(entry.snapshot.monthLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "indianrupeesign.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
                    .widgetAccentable()
            }

            Spacer(minLength: 8)

            Text(WidgetINRFormatter.format(entry.snapshot.totalSpent))
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
                .widgetAccentable()

            Spacer(minLength: 8)

            Text(entry.snapshot.sinceLabel)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - 2. Landscape Rectangular (Medium) Widget — Total Spend + Top 4 Categories

struct MonthlyCategoriesMediumWidget: Widget {
    let kind = "MonthlyCategoriesMediumWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonthlySpendTimelineProvider()) { entry in
            MonthlyCategoriesMediumView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Spend & Top Categories")
        .description("Shows your net INR spend from the 1st and your top 4 spending categories.")
        .supportedFamilies([.systemMedium])
    }
}

private struct MonthlyCategoriesMediumView: View {
    let entry: MonthlySpendEntry

    private var maxCategoryAmount: Double {
        max(entry.snapshot.topCategories.first?.amount ?? 0, 1)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            leftSummaryColumn
                .frame(width: 122, alignment: .leading)

            Divider()

            rightCategoriesColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var leftSummaryColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.snapshot.monthLabel.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(entry.snapshot.sinceLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(WidgetINRFormatter.format(entry.snapshot.totalSpent))
                .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
                .widgetAccentable()

            Spacer(minLength: 6)

            Text(
                entry.snapshot.expenseCount == 1
                    ? "1 expense"
                    : "\(entry.snapshot.expenseCount) expenses"
            )
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxHeight: .infinity, alignment: .leading)
    }

    private var rightCategoriesColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TOP CATEGORIES")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)

            if entry.snapshot.topCategories.isEmpty {
                Spacer(minLength: 4)
                Text("No expenses logged \(entry.snapshot.sinceLabel.lowercased()).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(entry.snapshot.topCategories.prefix(4), id: \.name) { category in
                        categoryRow(category)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func categoryRow(_ category: WidgetSpendSnapshot.CategorySummary) -> some View {
        let tintColor = Color(widgetHex: category.colorHex)
        let ratio = min(1.0, max(0.08, category.amount / maxCategoryAmount))

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: category.sfSymbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tintColor)
                    .frame(width: 13)

                Text(category.name)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(WidgetINRFormatter.format(category.amount))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                    Capsule()
                        .fill(tintColor)
                        .frame(width: geo.size.width * ratio)
                        .widgetAccentable()
                }
            }
            .frame(height: 3)
        }
    }
}

// MARK: - 3. Quick Receipt Scanner Widget (Deep-Link)

struct ScanReceiptWidget: Widget {
    let kind = "ScanReceiptWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MonthlySpendTimelineProvider()) { entry in
            ScanReceiptWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "laysexpensetracker://scan-receipt")!)
        }
        .configurationDisplayName("Scan Receipt")
        .description("One-tap shortcut to scan a receipt or payment screenshot on-device.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct ScanReceiptWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MonthlySpendEntry

    var body: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "doc.viewfinder.fill")
                    .font(.title3)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: "doc.viewfinder.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.tint)
                        .widgetAccentable()
                    Spacer()
                    Text("OCR")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.18), in: Capsule())
                }

                Spacer(minLength: 8)

                Text("Scan Receipt")
                    .font(.headline.weight(.bold))
                    .lineLimit(1)

                Text("Photo or UPI screenshot")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 6)

                Text("Month: \(WidgetINRFormatter.format(entry.snapshot.totalSpent))")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Previews

#Preview("Small Spend", as: .systemSmall) {
    MonthlySpendSmallWidget()
} timeline: {
    MonthlySpendEntry(date: .now, snapshot: WidgetSnapshotReader.samplePreviewSnapshot())
}

#Preview("Medium Spend & Categories", as: .systemMedium) {
    MonthlyCategoriesMediumWidget()
} timeline: {
    MonthlySpendEntry(date: .now, snapshot: WidgetSnapshotReader.samplePreviewSnapshot())
}

#Preview("Scan Receipt", as: .systemSmall) {
    ScanReceiptWidget()
} timeline: {
    MonthlySpendEntry(date: .now, snapshot: WidgetSnapshotReader.samplePreviewSnapshot())
}
