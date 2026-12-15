import AppIntents
import Foundation
import SwiftData
import SwiftUI

struct GetCurrentMonthSpendIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Current Month Spend"
    static let description = IntentDescription(
        "Shows your net INR spend in the current month starting from the 1st of the month (refunds netted, internal transfers excluded)."
    )
    static let supportedModes: IntentModes = [.background]

    @Parameter(
        title: "Include Pending Approval",
        description: "Include expenses waiting in the Needs Approval queue.",
        default: false
    )
    var includePendingApproval: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Get current month spend") {
            \.$includePendingApproval
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let context = PersistenceController.shared.container.mainContext
        _ = await ShareIntakeService.drainPendingIntakes(in: context)

        let now = Date()
        let calendar = Calendar.current
        let startOfMonth = calendar.dateInterval(of: .month, for: now)?.start
            ?? calendar.date(from: calendar.dateComponents([.year, .month], from: now))
            ?? now

        let expenses = (try? context.fetch(FetchDescriptor<Expense>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<ExpenseCategory>())) ?? []

        let summary = SpendingQueryService.monthlySpendSummary(
            expenses: expenses,
            categories: categories,
            monthDate: now,
            includePending: includePendingApproval
        )

        let topCategories = summary.categories
            .prefix(3)
            .map { (name: $0.name, amount: $0.netDouble) }

        let monthlyBudget = AppGroupDefaults.shared.object(forKey: AppGroupDefaults.monthlyBudgetKey) as? Double ?? 40000
        let formattedTotal = INRFormatter.formatDecimal(summary.netSpentDecimal)
        let startLabel = startOfMonth.formatted(.dateTime.day().month(.abbreviated))
        let endLabel = now.formatted(.dateTime.day().month(.abbreviated).year())
        let countLabel = summary.expenseCount == 1 ? "1 expense" : "\(summary.expenseCount) expenses"

        var dialogText = "Your net spend is \(formattedTotal) since \(startLabel) across \(countLabel)."
        if !includePendingApproval && summary.pendingCount > 0 {
            let pendingLabel = summary.pendingCount == 1 ? "1 is" : "\(summary.pendingCount) are"
            dialogText += " \(pendingLabel) awaiting approval."
        }

        return .result(
            value: formattedTotal,
            dialog: IntentDialog(stringLiteral: dialogText),
            view: CurrentMonthSpendSnippetView(
                totalSpent: summary.netSpentDouble,
                monthlyBudget: monthlyBudget,
                expenseCount: summary.expenseCount,
                pendingCount: includePendingApproval ? 0 : summary.pendingCount,
                dateRangeLabel: "\(startLabel) – \(endLabel)",
                topCategories: topCategories
            )
        )
    }
}

private struct CurrentMonthSpendSnippetView: View {
    let totalSpent: Double
    let monthlyBudget: Double
    let expenseCount: Int
    let pendingCount: Int
    let dateRangeLabel: String
    let topCategories: [(name: String, amount: Double)]

    private var budgetProgress: Double {
        guard monthlyBudget > 0 else { return 0 }
        return min(totalSpent / monthlyBudget, 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current Month Net Spend")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(INRFormatter.format(totalSpent))
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                }

                Spacer()

                Text(dateRangeLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Text(expenseCount == 1 ? "1 expense" : "\(expenseCount) expenses")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if pendingCount > 0 {
                    Text("• \(pendingCount) pending")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }

            if monthlyBudget > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: budgetProgress)
                        .tint(totalSpent > monthlyBudget ? .red : .accentColor)

                    HStack {
                        Text("Budget \(INRFormatter.format(monthlyBudget))")
                        Spacer()
                        Text("\(Int(((totalSpent / monthlyBudget) * 100).rounded()))% used")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            if !topCategories.isEmpty {
                Divider()

                VStack(spacing: 6) {
                    ForEach(topCategories, id: \.name) { item in
                        HStack {
                            Text(item.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(INRFormatter.format(item.amount))
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                    }
                }
            }
        }
        .padding(16)
    }
}
