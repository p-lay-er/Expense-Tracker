import SwiftData
import SwiftUI

struct AccountDetailTarget: Identifiable, Hashable {
    let id: String
    let normalizedKey: String
    let initialMonth: Date?
}

struct AccountAliasTarget: Identifiable, Hashable {
    let id: String
    let normalizedKey: String
}

struct AccountDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Expense.date, order: .reverse) private var allExpenses: [Expense]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query private var aliases: [AccountAlias]
    @Query(sort: \MoneyBlock.blockedAt, order: .reverse) private var allMoneyBlocks: [MoneyBlock]

    let target: AccountDetailTarget

    @State private var scope: Scope = .selectedMonth
    @State private var selectedExpense: Expense?
    @State private var showAliasEditor = false
    @State private var blockToSettle: MoneyBlock?
    @State private var showAddBlockSheet = false

    private enum Scope: String, CaseIterable, Identifiable {
        case selectedMonth
        case allTime

        var id: String { rawValue }

        var title: String {
            switch self {
            case .selectedMonth: return "Selected Month"
            case .allTime: return "All Time"
            }
        }
    }

    private var isUnassigned: Bool {
        target.normalizedKey == AccountKeyNormalizer.unassignedKey
    }

    private var categoryLookup: [String: ExpenseCategory] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0) })
    }

    private var aliasLookup: [String: AccountAlias] {
        AccountKeyNormalizer.aliasDictionary(from: aliases)
    }

    private var currentAlias: AccountAlias? {
        guard !isUnassigned else { return nil }
        return AccountKeyNormalizer.alias(for: target.normalizedKey, in: aliasLookup)
    }

    private var accountAllExpenses: [Expense] {
        allExpenses.filter { expense in
            guard !expense.isPendingApproval else { return false }
            let key = AccountKeyNormalizer.normalize(expense.accountHint)
            if isUnassigned {
                return key.isEmpty
            }
            return !key.isEmpty && key.localizedCaseInsensitiveCompare(target.normalizedKey) == .orderedSame
        }
    }

    private var accountMoneyBlocks: [MoneyBlock] {
        allMoneyBlocks.filter { block in
            let key = AccountKeyNormalizer.normalize(block.accountHint)
            if isUnassigned {
                return key.isEmpty
            }
            return !key.isEmpty && key.localizedCaseInsensitiveCompare(target.normalizedKey) == .orderedSame
        }
    }

    private var activeAccountBlocks: [MoneyBlock] {
        accountMoneyBlocks.filter(\.isActive)
    }

    private var totalBlockedOnAccount: Double {
        SpendingQueryService.totalActiveBlockedAmount(in: accountMoneyBlocks)
    }

    private var scopedTransactions: [Expense] {
        guard scope == .selectedMonth, let month = target.initialMonth else {
            return accountAllExpenses
        }
        let calendar = Calendar.current
        return accountAllExpenses.filter {
            calendar.isDate($0.date, equalTo: month, toGranularity: .month)
        }
    }

    private var scopedSpendTransactions: [Expense] {
        scopedTransactions.filter { $0.transactionKind == .expense || $0.transactionKind == .refund }
    }

    private var totalSpent: Double {
        let records = SpendingQueryService.snapshots(from: scopedTransactions)
        let net = SpendingMath.netSpend(in: records, from: Date.distantPast, toExclusive: Date.distantFuture)
        return NSDecimalNumber(decimal: net).doubleValue
    }

    private var resolvedKind: AccountKind {
        if let currentAlias { return currentAlias.kind }
        if isUnassigned { return .other }
        return AccountKeyNormalizer.inferredKind(for: target.normalizedKey, expenses: accountAllExpenses)
    }

    private var resolvedTitle: String {
        if isUnassigned { return "Unspecified Account" }
        if let currentAlias, !currentAlias.displayName.isEmpty {
            return currentAlias.displayName
        }
        let issuer = AccountKeyNormalizer.inferredBankOrIssuer(from: accountAllExpenses)
        return issuer.isEmpty ? target.normalizedKey : "\(issuer) \(target.normalizedKey)"
    }

    private var categoryTotals: [(name: String, total: Double)] {
        let records = SpendingQueryService.snapshots(from: scopedTransactions)
        var gross: [String: Decimal] = [:]
        var refunds: [String: Decimal] = [:]
        for item in records where !item.isPendingApproval {
            switch item.transactionKind {
            case .expense:
                gross[item.categoryName, default: 0] += item.amountDecimal
            case .refund:
                refunds[item.categoryName, default: 0] += item.amountDecimal
            case .income, .internalTransfer:
                break
            }
        }
        let names = Set(gross.keys).union(refunds.keys)
        return names.compactMap { name in
            let net = max(Decimal.zero, (gross[name] ?? 0) - (refunds[name] ?? 0))
            guard net > 0 else { return nil }
            return (name: name, total: NSDecimalNumber(decimal: net).doubleValue)
        }
        .sorted { $0.total > $1.total }
    }

    private var cycleMetrics: (label: String, spend: Double)? {
        guard let currentAlias, currentAlias.billingCycleStartDay > 1 else { return nil }
        let window = SpendingMath.billingCycleWindow(
            startDay: currentAlias.billingCycleStartDay,
            containing: Date()
        )
        let records = SpendingQueryService.snapshots(from: accountAllExpenses)
        let net = SpendingMath.netSpend(in: records, from: window.start, toExclusive: window.endExclusive)
        return (window.label, NSDecimalNumber(decimal: net).doubleValue)
    }

    private var milestoneMetrics: (periodLabel: String, spent: Double, target: Double)? {
        guard let currentAlias, currentAlias.milestoneTargetAmount > 0 else { return nil }
        let window = SpendingMath.milestoneWindow(
            period: currentAlias.milestonePeriod,
            billingCycleStartDay: currentAlias.billingCycleStartDay,
            containing: Date()
        )
        let records = SpendingQueryService.snapshots(from: accountAllExpenses)
        let net = SpendingMath.netSpend(in: records, from: window.start, toExclusive: window.endExclusive)
        return (currentAlias.milestonePeriod.displayName, NSDecimalNumber(decimal: net).doubleValue, currentAlias.milestoneTargetAmount)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: resolvedKind.sfSymbol)
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 44, height: 44)
                                .background(Color.accentColor.opacity(0.14), in: Circle())

                            VStack(alignment: .leading, spacing: 3) {
                                Text(resolvedTitle)
                                    .font(.headline)

                                if !isUnassigned {
                                    HStack(spacing: 6) {
                                        Text(resolvedKind.displayName)
                                        Text("•")
                                        Text(target.normalizedKey)
                                        if let issuer = currentAlias?.bankOrIssuer, !issuer.isEmpty {
                                            Text("•")
                                            Text(issuer)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                } else {
                                    Text("Transactions without a card or account number")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if target.initialMonth != nil {
                            Picker("Scope", selection: $scope) {
                                ForEach(Scope.allCases) { item in
                                    Text(item.title).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Net Spent")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(INRFormatter.format(totalSpent))
                                    .font(.title2.weight(.bold).monospacedDigit())
                            }
                            if totalBlockedOnAccount > 0 {
                                Spacer()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Blocked")
                                        .font(.caption)
                                        .foregroundStyle(.indigo)
                                    Text(INRFormatter.format(totalBlockedOnAccount))
                                        .font(.title3.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.indigo)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Transactions")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("\(scopedSpendTransactions.count)")
                                    .font(.title3.weight(.semibold).monospacedDigit())
                            }
                        }

                        if !isUnassigned {
                            Button {
                                showAliasEditor = true
                            } label: {
                                Label(
                                    currentAlias == nil ? "Name & Configure Card / Account" : "Edit Name, Cycle & Milestone",
                                    systemImage: "pencil.line"
                                )
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(.vertical, 6)
                }

                if cycleMetrics != nil || milestoneMetrics != nil {
                    Section("Billing Cycle & Milestones") {
                        if let cycleMetrics {
                            LabeledContent("Current Cycle (\(cycleMetrics.label))", value: INRFormatter.format(cycleMetrics.spend))
                        }
                        if let milestone = milestoneMetrics {
                            let ratio = milestone.target > 0 ? min(1.0, max(0, milestone.spent / milestone.target)) : 0
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(milestone.periodLabel) Milestone")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text("\(INRFormatter.format(milestone.spent)) / \(INRFormatter.format(milestone.target))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: ratio)
                                    .tint(ratio >= 1.0 ? .green : .accentColor)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if !accountMoneyBlocks.isEmpty || !isUnassigned {
                    Section {
                        if activeAccountBlocks.isEmpty && accountMoneyBlocks.isEmpty {
                            Text("No blocked mandates on this account.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(accountMoneyBlocks) { block in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(block.title.isEmpty ? "IPO Mandate" : block.title)
                                                .font(.subheadline.weight(.semibold))
                                            HStack(spacing: 6) {
                                                Label(block.status.displayName, systemImage: block.status.sfSymbol)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(block.isActive ? .indigo : (block.status == .unblocked ? .teal : .orange))
                                                Text("• \(block.blockedAt.formatted(date: .abbreviated, time: .omitted))")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                        Text(INRFormatter.format(block.status == .deducted ? block.deductedAmount : block.amount))
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(block.isActive ? .indigo : .primary)
                                    }

                                    if block.isActive {
                                        HStack(spacing: 8) {
                                            Button("Unblocked") {
                                                MoneyBlockLifecycle.markUnblocked(block, in: modelContext)
                                            }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.bordered)
                                            .tint(.teal)

                                            Button("Allotted & Deduct") {
                                                blockToSettle = block
                                            }
                                            .font(.caption.weight(.semibold))
                                            .buttonStyle(.borderedProminent)
                                            .tint(.indigo)
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        if !isUnassigned {
                            Button {
                                showAddBlockSheet = true
                            } label: {
                                Label("Block Money on This Account", systemImage: "lock.fill")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    } header: {
                        Text("Blocked Funds (\(activeAccountBlocks.count) Active)")
                    }
                }

                if !categoryTotals.isEmpty {
                    Section("Top Categories on This Account") {
                        ForEach(categoryTotals, id: \.name) { entry in
                            HStack {
                                CategoryIconBadge(
                                    category: categoryLookup[entry.name],
                                    fallbackName: entry.name,
                                    size: 30
                                )
                                Text(entry.name)
                                    .font(.subheadline)
                                Spacer()
                                Text(INRFormatter.format(entry.total))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                            }
                        }
                    }
                }

                Section("Transactions (\(scopedTransactions.count))") {
                    if scopedTransactions.isEmpty {
                        Text("No approved transactions in this period.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(scopedTransactions) { expense in
                            Button {
                                selectedExpense = expense
                            } label: {
                                ExpenseRowView(
                                    expense: expense,
                                    category: categoryLookup[expense.categoryName],
                                    accountDisplayName: currentAlias?.displayName
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(isUnassigned ? "Unspecified Account" : target.normalizedKey)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showAliasEditor) {
                AccountAliasEditorSheet(normalizedKey: target.normalizedKey)
            }
            .sheet(item: $selectedExpense) { expense in
                ExpenseDetailSheet(expense: expense)
            }
            .sheet(item: $blockToSettle) { block in
                AllotmentSettlementSheet(block: block, categories: categories)
            }
            .sheet(isPresented: $showAddBlockSheet) {
                AddMoneyBlockSheet(initialAccountHint: isUnassigned ? "" : target.normalizedKey)
            }
        }
    }
}

struct AccountAliasEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query private var aliases: [AccountAlias]
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]

    let normalizedKey: String

    @State private var displayName = ""
    @State private var bankOrIssuer = ""
    @State private var kind: AccountKind = .creditCard
    @State private var billingCycleStartDay = 1
    @State private var milestoneTargetText = ""
    @State private var milestonePeriod: MilestonePeriod = .monthly
    @State private var didLoad = false

    private var cleanKey: String {
        AccountKeyNormalizer.normalize(normalizedKey)
    }

    private var existingAlias: AccountAlias? {
        AccountKeyNormalizer.alias(
            for: cleanKey,
            in: AccountKeyNormalizer.aliasDictionary(from: aliases)
        )
    }

    private var matchingExpenses: [Expense] {
        expenses.filter {
            AccountKeyNormalizer.normalize($0.accountHint)
                .localizedCaseInsensitiveCompare(cleanKey) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Detected Identifier") {
                    LabeledContent("Account / Card Key", value: cleanKey)
                    LabeledContent("Matched Transactions", value: "\(matchingExpenses.count)")
                }

                Section {
                    TextField("Nickname (e.g. HDFC Millennia, Salary A/c)", text: $displayName)
                    Picker("Account Type", selection: $kind) {
                        ForEach(AccountKind.allCases) { option in
                            Label(option.displayName, systemImage: option.sfSymbol)
                                .tag(option)
                        }
                    }
                    TextField("Bank / Issuer (e.g. HDFC Bank, ICICI)", text: $bankOrIssuer)
                } header: {
                    Text("Account Identity")
                } footer: {
                    Text("Once named, Insights and Transactions will recognize \"\(displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanKey : displayName)\" for all expenses on \(cleanKey).")
                }

                Section {
                    Stepper("Cycle Starts on Day \(billingCycleStartDay)", value: $billingCycleStartDay, in: 1...28)

                    Picker("Milestone Period", selection: $milestonePeriod) {
                        ForEach(MilestonePeriod.allCases) { period in
                            Text(period.displayName).tag(period)
                        }
                    }

                    HStack {
                        Text("₹")
                            .foregroundStyle(.secondary)
                        TextField("Milestone Spend Target (Optional)", text: $milestoneTargetText)
                            .keyboardType(.numberPad)
                    }
                } header: {
                    Text("Statement Cycle & Spend Milestones")
                } footer: {
                    Text("Track card fee waiver or reward milestones across your actual statement cycle, quarter, or year.")
                }

                if existingAlias != nil {
                    Section {
                        Button("Remove Custom Name", role: .destructive) {
                            if let existingAlias {
                                modelContext.delete(existingAlias)
                                try? modelContext.save()
                            }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existingAlias == nil ? "Name Account" : "Edit Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveAlias()
                    }
                    .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if let existingAlias {
                    displayName = existingAlias.displayName
                    bankOrIssuer = existingAlias.bankOrIssuer
                    kind = existingAlias.kind
                    billingCycleStartDay = existingAlias.billingCycleStartDay
                    milestonePeriod = existingAlias.milestonePeriod
                    milestoneTargetText = existingAlias.milestoneTargetAmount > 0
                        ? String(Int(existingAlias.milestoneTargetAmount))
                        : ""
                } else {
                    kind = AccountKeyNormalizer.inferredKind(for: cleanKey, expenses: matchingExpenses)
                    bankOrIssuer = AccountKeyNormalizer.inferredBankOrIssuer(from: matchingExpenses)
                }
            }
        }
    }

    private func saveAlias() {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let targetAmount = Double(milestoneTargetText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        if let existingAlias {
            existingAlias.displayName = trimmedName
            existingAlias.bankOrIssuer = bankOrIssuer.trimmingCharacters(in: .whitespacesAndNewlines)
            existingAlias.kind = kind
            existingAlias.billingCycleStartDay = billingCycleStartDay
            existingAlias.milestoneTargetAmount = max(0, targetAmount)
            existingAlias.milestonePeriod = milestonePeriod
            existingAlias.updatedAt = Date()
        } else {
            let created = AccountAlias(
                accountKey: cleanKey,
                displayName: trimmedName,
                bankOrIssuer: bankOrIssuer,
                kind: kind,
                billingCycleStartDay: billingCycleStartDay,
                milestoneTargetAmount: max(0, targetAmount),
                milestonePeriod: milestonePeriod
            )
            modelContext.insert(created)
        }

        try? modelContext.save()
        dismiss()
    }
}

struct AccountsManagerView: View {
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query private var aliases: [AccountAlias]
    @Query(sort: \MoneyBlock.blockedAt, order: .reverse) private var moneyBlocks: [MoneyBlock]

    @State private var selectedDetail: AccountDetailTarget?
    @State private var editingAliasTarget: AccountAliasTarget?

    private var allSummaries: [AccountSpendingSummary] {
        SpendingQueryService.summarizeAccounts(
            expenses: expenses,
            aliases: aliases,
            moneyBlocks: moneyBlocks,
            monthDate: nil
        )
    }

    var body: some View {
        List {
            if allSummaries.isEmpty {
                ContentUnavailableView(
                    "No Accounts Detected Yet",
                    systemImage: "creditcard",
                    description: Text("Cards and bank accounts extracted from your SMS alerts (like XX1359) will appear here so you can name them.")
                )
            } else {
                Section {
                    ForEach(allSummaries) { summary in
                        Button {
                            selectedDetail = AccountDetailTarget(
                                id: summary.id,
                                normalizedKey: summary.normalizedKey,
                                initialMonth: nil
                            )
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: summary.kind.sfSymbol)
                                    .font(.title3)
                                    .foregroundStyle(summary.isUnassigned ? Color.secondary : Color.accentColor)
                                    .frame(width: 36, height: 36)
                                    .background(
                                        (summary.isUnassigned ? Color.secondary : Color.accentColor).opacity(0.14),
                                        in: Circle()
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(summary.secondaryLabel) • \(summary.transactionCount) \(summary.transactionCount == 1 ? "txn" : "txns")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if let target = summary.alias?.milestoneTargetAmount, target > 0 {
                                        let ratio = min(1.0, max(0, summary.milestoneSpent / target))
                                        ProgressView(value: ratio)
                                            .tint(ratio >= 1.0 ? .green : .accentColor)
                                            .padding(.top, 2)
                                    }
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(INRFormatter.format(summary.totalSpent))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)

                                    if summary.hasBlockedFunds {
                                        Label(INRFormatter.format(summary.blockedAmount), systemImage: "lock.fill")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.indigo)
                                    }

                                    if !summary.isUnassigned && summary.alias == nil {
                                        Button("Name") {
                                            editingAliasTarget = AccountAliasTarget(
                                                id: summary.normalizedKey,
                                                normalizedKey: summary.normalizedKey
                                            )
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Tap any card or account to see net spend, billing cycle totals, and milestone progress.")
                }
            }
        }
        .navigationTitle("Cards & Accounts")
        .sheet(item: $selectedDetail) { target in
            AccountDetailSheet(target: target)
        }
        .sheet(item: $editingAliasTarget) { target in
            AccountAliasEditorSheet(normalizedKey: target.normalizedKey)
        }
    }
}
