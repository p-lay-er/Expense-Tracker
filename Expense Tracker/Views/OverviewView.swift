import SwiftData
import SwiftUI

struct OverviewView: View {
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query private var accountAliases: [AccountAlias]
    @Query(sort: \MoneyBlock.blockedAt, order: .reverse) private var moneyBlocks: [MoneyBlock]

    @AppStorage(AppGroupDefaults.monthlyBudgetKey, store: AppGroupDefaults.shared)
    private var monthlyOverallBudget: Double = 40000

    @State private var showingAddExpense = false
    @State private var initialEntryMode: AddExpenseSheet.EntryMode = .pasteMessage
    @State private var selectedExpense: Expense?

    private var categoryLookup: [String: ExpenseCategory] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0) })
    }

    private var aliasLookup: [String: AccountAlias] {
        AccountKeyNormalizer.aliasDictionary(from: accountAliases)
    }

    private var pendingExpenses: [Expense] {
        expenses.filter(\.isPendingApproval)
    }

    private var activeMoneyBlocks: [MoneyBlock] {
        moneyBlocks.filter(\.isActive)
    }

    private var totalBlockedAmount: Double {
        SpendingQueryService.totalActiveBlockedAmount(in: moneyBlocks)
    }

    private var monthSummary: MonthlySpendSummary {
        SpendingQueryService.monthlySpendSummary(
            expenses: expenses,
            categories: categories,
            monthDate: Date()
        )
    }

    private var netSpentThisMonth: Double {
        monthSummary.netSpentDouble
    }

    private var totalRefundsThisMonth: Double {
        monthSummary.refundsNettedDouble
    }

    private var topCategoryTotals: [(categoryName: String, total: Double)] {
        monthSummary.categories
            .prefix(4)
            .map { (categoryName: $0.name, total: $0.netDouble) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                GlassEffectContainer(spacing: 14) {
                    heroSummaryCard

                    if !activeMoneyBlocks.isEmpty {
                        moneyBlockedBannerCard
                    }

                    if !pendingExpenses.isEmpty {
                        approvalBannerCard
                    }
                }

                if !topCategoryTotals.isEmpty {
                    topCategoriesCard
                }

                recentTransactionsSection
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .navigationTitle("Lay's Expense Tracker")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    initialEntryMode = .pasteMessage
                    showingAddExpense = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Expense")
            }
        }
        .sheet(isPresented: $showingAddExpense) {
            AddExpenseSheet(initialMode: initialEntryMode)
        }
        .sheet(item: $selectedExpense) { expense in
            ExpenseDetailSheet(expense: expense)
        }
    }

    private var heroSummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Date.now, format: .dateTime.month(.wide).year())
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(INRFormatter.format(netSpentThisMonth))
                        .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    Label(
                        ExpenseParserService.isAppleIntelligenceAvailable ? "On-Device AI" : "Local Parser",
                        systemImage: ExpenseParserService.isAppleIntelligenceAvailable ? "apple.intelligence" : "cpu"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())

                    Text("\(monthSummary.expenseCount) transactions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if monthlyOverallBudget > 0 {
                let ratio = min(1.0, max(0, netSpentThisMonth / monthlyOverallBudget))
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: ratio)
                        .tint(ratio >= 0.9 ? .red : (ratio >= 0.7 ? .orange : .accentColor))

                    HStack {
                        Text("Monthly budget: \(INRFormatter.format(monthlyOverallBudget))")
                        Spacer()
                        let remaining = max(0, monthlyOverallBudget - netSpentThisMonth)
                        Text("\(INRFormatter.format(remaining)) left")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if totalRefundsThisMonth > 0 {
                HStack {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(.green)
                    Text("Net of \(INRFormatter.format(totalRefundsThisMonth)) in refunds this month")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
    }

    private var moneyBlockedBannerCard: some View {
        let accountsSummaryText: String = {
            let labels = Array(Set(activeMoneyBlocks.map { $0.resolvedAccountLabel(using: aliasLookup) })).sorted()
            if labels.isEmpty { return "Tap to manage blocked IPO / mandate funds" }
            if labels.count == 1 { return "Held in \(labels[0])" }
            return "Held across \(labels.count) accounts (\(labels.prefix(2).joined(separator: ", ")))"
        }()

        return NavigationLink {
            MoneyBlocksView()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.indigo.opacity(0.20))
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.indigo)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(INRFormatter.format(totalBlockedAmount)) blocked (\(activeMoneyBlocks.count) \(activeMoneyBlocks.count == 1 ? "mandate" : "mandates"))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(accountsSummaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .glassEffect(.regular.tint(.indigo.opacity(0.18)).interactive(), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private var approvalBannerCard: some View {
        NavigationLink {
            ApprovalQueueView()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.20))
                    Image(systemName: "tray.and.arrow.down.fill")
                        .foregroundStyle(.orange)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(pendingExpenses.count) \(pendingExpenses.count == 1 ? "message needs" : "messages need") category approval")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Low-confidence AI detections waiting for your review")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .glassEffect(.regular.tint(.orange.opacity(0.18)).interactive(), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private var topCategoriesCard: some View {
        let positiveTotal = topCategoryTotals.reduce(0.0) { $0 + max(0, $1.total) }
        let denominator = max(netSpentThisMonth, positiveTotal, 1)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Top Categories")
                .font(.headline)

            ForEach(topCategoryTotals, id: \.categoryName) { entry in
                let category = categoryLookup[entry.categoryName]
                let share = min(1.0, max(0, entry.total / denominator))
                VStack(spacing: 6) {
                    HStack {
                        Label(entry.categoryName, systemImage: category?.sfSymbol ?? "tag.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(INRFormatter.format(entry.total))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    ProgressView(value: share)
                        .tint(category?.color ?? .accentColor)
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var recentTransactionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent Activity")
                    .font(.headline)
                Spacer()
                if !expenses.isEmpty {
                    Text("\(expenses.count) total")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if expenses.isEmpty {
                ContentUnavailableView {
                    Label("No Expenses Yet", systemImage: "indianrupeesign.circle")
                } description: {
                    Text("Connect iPhone Shortcuts in Settings to auto-detect INR messages, or tap + to paste an SMS or add manually.")
                } actions: {
                    Button("Add Expense") {
                        initialEntryMode = .pasteMessage
                        showingAddExpense = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 20)
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(expenses.prefix(10)) { expense in
                        Button {
                            selectedExpense = expense
                        } label: {
                            ExpenseRowView(
                                expense: expense,
                                category: categoryLookup[expense.categoryName],
                                accountDisplayName: AccountKeyNormalizer.alias(for: expense.accountHint, in: aliasLookup)?.displayName
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
