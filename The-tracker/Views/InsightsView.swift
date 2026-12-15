import Charts
import SwiftData
import SwiftUI

struct InsightsView: View {
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query private var accountAliases: [AccountAlias]
    @Query(sort: \MoneyBlock.blockedAt, order: .reverse) private var moneyBlocks: [MoneyBlock]

    @State private var selectedMonth = Date()
    @State private var questionText = ""
    @State private var aiAnswer: String?
    @State private var isAskingAI = false
    @State private var selectedAccountDetail: AccountDetailTarget?
    @State private var editingAccountAlias: AccountAliasTarget?
    @State private var showingExportSheet = false

    private struct CategorySlice: Identifiable {
        let id: String
        let name: String
        let total: Double
        let color: Color
    }

    private struct DailySpend: Identifiable {
        let id: Int
        let day: Int
        let total: Double
    }

    private var categoryLookup: [String: ExpenseCategory] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0) })
    }

    private var monthSummary: MonthlySpendSummary {
        SpendingQueryService.monthlySpendSummary(
            expenses: expenses,
            categories: categories,
            monthDate: selectedMonth
        )
    }

    private var monthExpenses: [Expense] {
        let calendar = Calendar.current
        return expenses.filter {
            !$0.isPendingApproval
                && $0.transactionKind == .expense
                && calendar.isDate($0.date, equalTo: selectedMonth, toGranularity: .month)
        }
    }

    private var totalMonthSpend: Double {
        monthSummary.netSpentDouble
    }

    private var categorySlices: [CategorySlice] {
        monthSummary.categories
            .filter { $0.netDouble > 0 }
            .map { entry in
                CategorySlice(
                    id: entry.name,
                    name: entry.name,
                    total: entry.netDouble,
                    color: categoryLookup[entry.name]?.color ?? Color(hex: "#64748B")
                )
            }
    }

    private var dailySpends: [DailySpend] {
        let calendar = Calendar.current
        var byDay: [Int: Decimal] = [:]
        for expense in expenses where !expense.isPendingApproval && calendar.isDate(expense.date, equalTo: selectedMonth, toGranularity: .month) {
            let day = calendar.component(.day, from: expense.date)
            let amount = SpendingMath.decimal(from: expense.amount)
            switch expense.transactionKind {
            case .expense:
                byDay[day, default: 0] += amount
            case .refund:
                byDay[day, default: 0] -= amount
            case .income, .internalTransfer:
                break
            }
        }
        return byDay
            .sorted { $0.key < $1.key }
            .map { DailySpend(id: $0.key, day: $0.key, total: max(0, NSDecimalNumber(decimal: $0.value).doubleValue)) }
    }

    private var topMerchants: [(name: String, total: Double, count: Int)] {
        var grouped: [String: (total: Decimal, count: Int)] = [:]
        for expense in monthExpenses {
            let current = grouped[expense.merchant] ?? (0, 0)
            grouped[expense.merchant] = (current.total + SpendingMath.decimal(from: expense.amount), current.count + 1)
        }
        return grouped
            .sorted { $0.value.total > $1.value.total }
            .prefix(5)
            .map { (name: $0.key, total: NSDecimalNumber(decimal: $0.value.total).doubleValue, count: $0.value.count) }
    }

    private var accountSummaries: [AccountSpendingSummary] {
        SpendingQueryService.summarizeAccounts(
            expenses: expenses,
            aliases: accountAliases,
            moneyBlocks: moneyBlocks,
            monthDate: selectedMonth
        )
    }

    private var hasAnyBlockedFunds: Bool {
        moneyBlocks.contains(where: \.isActive)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                monthSelectorCard
                askAICard

                if monthExpenses.isEmpty && totalMonthSpend == 0 && !hasAnyBlockedFunds {
                    ContentUnavailableView(
                        "No Data for \(selectedMonth.formatted(.dateTime.month(.wide)))",
                        systemImage: "chart.pie",
                        description: Text("Approved INR expenses for this month will appear here.")
                    )
                    .padding(.vertical, 24)
                } else {
                    if !categorySlices.isEmpty || totalMonthSpend > 0 {
                        categoryDonutCard
                    }
                    cardsAndAccountsCard
                    if !dailySpends.isEmpty {
                        dailyTrendCard
                    }
                    categoryBudgetsCard
                    if !topMerchants.isEmpty {
                        topMerchantsCard
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Insights")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingExportSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export Month Report")
            }
        }
        .sheet(item: $selectedAccountDetail) { target in
            AccountDetailSheet(target: target)
        }
        .sheet(item: $editingAccountAlias) { target in
            AccountAliasEditorSheet(normalizedKey: target.normalizedKey)
        }
        .sheet(isPresented: $showingExportSheet) {
            ExportDataSheet(initialMonth: selectedMonth)
        }
    }

    private var monthSelectorCard: some View {
        HStack {
            Button {
                shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline)
                    .padding(8)
            }

            Spacer()

            VStack(spacing: 2) {
                Text(selectedMonth, format: .dateTime.month(.wide).year())
                    .font(.headline)
                Text("Net Spend: \(INRFormatter.format(totalMonthSpend))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.headline)
                    .padding(8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var askAICard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Ask Apple Intelligence (Local)", systemImage: "apple.intelligence")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("e.g. How much did I spend on food?", text: $questionText)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send)
                    .onSubmit {
                        Task { await submitQuestion(questionText) }
                    }

                Button {
                    Task { await submitQuestion(questionText) }
                } label: {
                    if isAskingAI {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                }
                .disabled(questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAskingAI)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([
                        "What is my top spending category?",
                        "How am I doing on budgets and milestones?",
                        "Summarize my top merchants"
                    ], id: \.self) { prompt in
                        Button(prompt) {
                            questionText = prompt
                            Task { await submitQuestion(prompt) }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    }
                }
            }

            if let aiAnswer {
                Text(aiAnswer)
                    .font(.callout)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var categoryDonutCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Spending by Category")
                .font(.headline)

            Chart(categorySlices) { slice in
                SectorMark(
                    angle: .value("Amount", slice.total),
                    innerRadius: .ratio(0.58),
                    angularInset: 2
                )
                .foregroundStyle(slice.color)
                .cornerRadius(4)
            }
            .frame(height: 220)
            .chartBackground { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let frame = geometry[anchor]
                        VStack(spacing: 2) {
                            Text("Net Total")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(INRFormatter.format(totalMonthSpend))
                                .font(.headline.monospacedDigit())
                        }
                        .position(x: frame.midX, y: frame.midY)
                    }
                }
            }

            VStack(spacing: 8) {
                ForEach(categorySlices) { slice in
                    HStack {
                        Circle()
                            .fill(slice.color)
                            .frame(width: 10, height: 10)
                        Text(slice.name)
                            .font(.subheadline)
                        Spacer()
                        Text(INRFormatter.format(slice.total))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var cardsAndAccountsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Cards & Accounts", systemImage: "creditcard.fill")
                    .font(.headline)

                Spacer()

                NavigationLink {
                    AccountsManagerView()
                } label: {
                    Text("Manage")
                        .font(.caption.weight(.semibold))
                }
            }

            ForEach(accountSummaries) { summary in
                let share = totalMonthSpend > 0 ? min(1.0, max(0, summary.totalSpent / totalMonthSpend)) : 0
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Button {
                            selectedAccountDetail = AccountDetailTarget(
                                id: summary.id,
                                normalizedKey: summary.normalizedKey,
                                initialMonth: selectedMonth
                            )
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: summary.kind.sfSymbol)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(summary.isUnassigned ? Color.secondary : Color.accentColor)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        (summary.isUnassigned ? Color.secondary : Color.accentColor).opacity(0.14),
                                        in: Circle()
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    HStack(spacing: 4) {
                                        Text(summary.secondaryLabel)
                                            .lineLimit(1)
                                        Text("•")
                                        Text("\(summary.transactionCount) \(summary.transactionCount == 1 ? "txn" : "txns")")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 6)

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(INRFormatter.format(summary.totalSpent))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                    Text("\(Int((share * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if !summary.isUnassigned && summary.alias == nil {
                            Button("Name") {
                                editingAccountAlias = AccountAliasTarget(
                                    id: summary.normalizedKey,
                                    normalizedKey: summary.normalizedKey
                                )
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }

                    ProgressView(value: share)
                        .tint(summary.isUnassigned ? .secondary : .accentColor)

                    if summary.hasBlockedFunds {
                        HStack(spacing: 6) {
                            Label(
                                "Blocked: \(INRFormatter.format(summary.blockedAmount)) (\(summary.activeBlockCount) active)",
                                systemImage: "lock.fill"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.indigo)
                            Spacer()
                        }
                    }

                    if let alias = summary.alias, alias.milestoneTargetAmount > 0 {
                        let mRatio = min(1.0, max(0, summary.milestoneSpent / alias.milestoneTargetAmount))
                        HStack {
                            Text("\(alias.milestonePeriod.displayName) milestone")
                            Spacer()
                            Text("\(INRFormatter.format(summary.milestoneSpent)) / \(INRFormatter.format(alias.milestoneTargetAmount)) (\(Int((mRatio * 100).rounded()))%)")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(mRatio >= 1.0 ? .green : .secondary)
                    }
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var dailyTrendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Daily Spend Trend")
                .font(.headline)

            Chart(dailySpends) { point in
                BarMark(
                    x: .value("Day", point.day),
                    y: .value("INR", point.total)
                )
                .foregroundStyle(Color.accentColor.gradient)
                .cornerRadius(4)
            }
            .frame(height: 170)
            .chartXAxisLabel("Day of Month")
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var categoryBudgetsCard: some View {
        let budgetedCategories = categories.filter { $0.monthlyBudget > 0 }
        return Group {
            if !budgetedCategories.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Category Budgets")
                        .font(.headline)

                    ForEach(budgetedCategories) { category in
                        let spent = categorySlices.first(where: { $0.name == category.name })?.total ?? 0
                        if spent > 0 {
                            let ratio = min(1.0, spent / category.monthlyBudget)
                            VStack(spacing: 5) {
                                HStack {
                                    Label(category.name, systemImage: category.sfSymbol)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text("\(INRFormatter.format(spent)) / \(INRFormatter.format(category.monthlyBudget))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: ratio)
                                    .tint(spent > category.monthlyBudget ? .red : category.color)
                            }
                        }
                    }
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private var topMerchantsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Top Merchants")
                .font(.headline)

            ForEach(topMerchants, id: \.name) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                        Text("\(item.count) \(item.count == 1 ? "transaction" : "transactions")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(INRFormatter.format(item.total))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func shiftMonth(by value: Int) {
        if let updated = Calendar.current.date(byAdding: .month, value: value, to: selectedMonth) {
            selectedMonth = updated
            aiAnswer = nil
        }
    }

    private func submitQuestion(_ prompt: String) async {
        isAskingAI = true
        aiAnswer = await ExpenseInsightsService.answerQuestion(
            prompt,
            expenses: expenses,
            aliases: accountAliases,
            categories: categories,
            moneyBlocks: moneyBlocks,
            monthDate: selectedMonth
        )
        isAskingAI = false
    }
}
