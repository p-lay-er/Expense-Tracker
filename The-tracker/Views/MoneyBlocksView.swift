import SwiftData
import SwiftUI

struct MoneyBlocksView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \MoneyBlock.blockedAt, order: .reverse) private var allBlocks: [MoneyBlock]
    @Query(sort: \AccountAlias.displayName) private var aliases: [AccountAlias]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @State private var showingAddSheet = false
    @State private var blockToSettle: MoneyBlock?

    private var aliasLookup: [String: AccountAlias] {
        AccountKeyNormalizer.aliasDictionary(from: aliases)
    }

    private var activeBlocks: [MoneyBlock] {
        allBlocks.filter(\.isActive)
    }

    private var resolvedBlocks: [MoneyBlock] {
        allBlocks.filter { !$0.isActive }
    }

    private var totalBlockedAmount: Double {
        SpendingQueryService.totalActiveBlockedAmount(in: allBlocks)
    }

    private var accountBlockedTotals: [(accountLabel: String, total: Double, count: Int)] {
        var grouped: [String: (label: String, total: Decimal, count: Int)] = [:]
        for block in activeBlocks {
            let norm = AccountKeyNormalizer.normalize(block.accountHint)
            let key = norm.isEmpty ? AccountKeyNormalizer.unassignedKey : norm.uppercased()
            let label = block.resolvedAccountLabel(using: aliasLookup)
            let current = grouped[key] ?? (label: label, total: 0, count: 0)
            grouped[key] = (
                label: label,
                total: current.total + SpendingMath.decimal(from: block.amount),
                count: current.count + 1
            )
        }
        return grouped.values
            .sorted { $0.total > $1.total }
            .map { (accountLabel: $0.label, total: NSDecimalNumber(decimal: $0.total).doubleValue, count: $0.count) }
    }

    var body: some View {
        List {
            summarySection

            if activeBlocks.isEmpty && resolvedBlocks.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Blocked Funds",
                        systemImage: "lock.open",
                        description: Text("When an IPO mandate is approved and money is blocked in your bank account, it will appear here until it is either unblocked or allotted & deducted.")
                    )
                }
            } else {
                activeBlocksSection

                if !resolvedBlocks.isEmpty {
                    resolvedBlocksSection
                }
            }
        }
        .navigationTitle("Money Blocking & Mandates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Block Money")
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddMoneyBlockSheet()
        }
        .sheet(item: $blockToSettle) { block in
            AllotmentSettlementSheet(block: block, categories: categories)
        }
    }

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total Currently Blocked")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(INRFormatter.format(totalBlockedAmount))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    }

                    Spacer()

                    Label(
                        "\(activeBlocks.count) active",
                        systemImage: activeBlocks.isEmpty ? "lock.open.fill" : "lock.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background((activeBlocks.isEmpty ? Color.secondary : Color.indigo).opacity(0.15), in: Capsule())
                    .foregroundStyle(activeBlocks.isEmpty ? Color.secondary : Color.indigo)
                }

                if !accountBlockedTotals.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Blocked by Account")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(accountBlockedTotals, id: \.accountLabel) { entry in
                            HStack {
                                Label(entry.accountLabel, systemImage: "building.columns.fill")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text(INRFormatter.format(entry.total))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }

                Text("Blocked amounts are held in your account for IPO mandates and excluded from monthly spend until allotted & deducted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var activeBlocksSection: some View {
        Section("Active Blocked Funds (\(activeBlocks.count))") {
            if activeBlocks.isEmpty {
                Text("No funds currently blocked.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(activeBlocks) { block in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(Color.indigo.opacity(0.15))
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(.indigo)
                            }
                            .frame(width: 36, height: 36)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(block.title.isEmpty ? "IPO Mandate" : block.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)

                                Label(block.resolvedAccountLabel(using: aliasLookup), systemImage: "building.columns")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 6) {
                                    Text("Blocked \(block.blockedAt.formatted(date: .abbreviated, time: .omitted))")
                                    if !block.mandateReference.isEmpty {
                                        Text("• Ref \(block.mandateReference)")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            Text(INRFormatter.format(block.amount))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.indigo)
                        }

                        HStack(spacing: 10) {
                            Button {
                                MoneyBlockLifecycle.markUnblocked(block, in: modelContext)
                            } label: {
                                Label("Unblocked", systemImage: "lock.open.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.teal)

                            Button {
                                blockToSettle = block
                            } label: {
                                Label("Allotted & Deduct", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.indigo)
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) {
                            deleteBlock(block)
                        }
                    }
                }
            }
        }
    }

    private var resolvedBlocksSection: some View {
        Section("Resolved History (\(resolvedBlocks.count))") {
            ForEach(resolvedBlocks) { block in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(block.title.isEmpty ? "IPO Mandate" : block.title)
                                .font(.subheadline.weight(.semibold))

                            Text(block.resolvedAccountLabel(using: aliasLookup))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                Label(block.status.displayName, systemImage: block.status.sfSymbol)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(block.status == .unblocked ? .teal : .orange)

                                if let resolvedAt = block.resolvedAt {
                                    Text("• \(resolvedAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            if block.status == .deducted {
                                Text(INRFormatter.format(block.deductedAmount))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                if block.releasedAmount > 0.01 {
                                    Text("\(INRFormatter.format(block.releasedAmount)) unblocked")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.teal)
                                }
                            } else {
                                Text(INRFormatter.format(block.amount))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text("Released")
                                    .font(.caption2)
                                    .foregroundStyle(.teal)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Delete", role: .destructive) {
                        deleteBlock(block)
                    }
                }
            }
        }
    }

    private func deleteBlock(_ block: MoneyBlock) {
        modelContext.delete(block)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
    }
}

struct AddMoneyBlockSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \AccountAlias.displayName) private var aliases: [AccountAlias]

    @State private var title = ""
    @State private var amountText = ""
    @State private var selectedPresetAccount = ""
    @State private var customAccountHint = ""
    @State private var mandateReference = ""
    @State private var blockedAt = Date()
    @State private var notes = ""

    init(initialAccountHint: String = "") {
        let norm = AccountKeyNormalizer.normalize(initialAccountHint)
        _customAccountHint = State(initialValue: norm)
    }

    private var resolvedAccountHint: String {
        let manual = AccountKeyNormalizer.normalize(customAccountHint)
        if !manual.isEmpty { return manual }
        return AccountKeyNormalizer.normalize(selectedPresetAccount)
    }

    private var canSave: Bool {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return false }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Blocked Mandate / IPO Details") {
                    TextField("IPO or Mandate Name (e.g. Bajaj Housing IPO)", text: $title)

                    HStack {
                        Text("₹")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Amount Blocked", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }

                    DatePicker("Blocked Date", selection: $blockedAt, displayedComponents: .date)
                }

                Section {
                    if !aliases.isEmpty {
                        Picker("Saved Account", selection: $selectedPresetAccount) {
                            Text("Enter Manually Below").tag("")
                            ForEach(aliases) { alias in
                                Text("\(alias.displayName) (\(alias.accountKey))")
                                    .tag(alias.accountKey)
                            }
                        }
                    }

                    TextField("Account Hint (e.g. XX4821)", text: $customAccountHint)
                        .textInputAutocapitalization(.characters)
                } header: {
                    Text("Account Where Funds Are Blocked")
                } footer: {
                    Text("Specify the bank account where this amount is blocked so you can track available vs blocked funds per account.")
                }

                Section("Optional Details") {
                    TextField("Mandate / UMN Reference", text: $mandateReference)
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .navigationTitle("Block Money")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveBlock() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private func saveBlock() {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(cleaned), amount > 0 else { return }

        let block = MoneyBlock(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: amount,
            accountHint: resolvedAccountHint,
            mandateReference: mandateReference.trimmingCharacters(in: .whitespacesAndNewlines),
            status: .blocked,
            blockedAt: blockedAt,
            source: .manual,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(block)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }
}

struct AllotmentSettlementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let block: MoneyBlock
    let categories: [ExpenseCategory]

    @State private var deductedAmountText: String
    @State private var categoryName: String
    @State private var settlementDate = Date()

    init(block: MoneyBlock, categories: [ExpenseCategory]) {
        self.block = block
        self.categories = categories
        _deductedAmountText = State(initialValue: String(format: "%.2f", block.amount))
        let defaultCat = categories.first(where: { $0.name.localizedCaseInsensitiveContains("invest") })?.name
            ?? categories.first(where: { $0.name == ExpenseCategory.fallbackCategoryName })?.name
            ?? categories.first?.name
            ?? ExpenseCategory.fallbackCategoryName
        _categoryName = State(initialValue: defaultCat)
    }

    private var parsedAmount: Double? {
        let cleaned = deductedAmountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Blocked Mandate") {
                    LabeledContent("IPO / Mandate", value: block.title.isEmpty ? "IPO Mandate" : block.title)
                    LabeledContent("Blocked Amount", value: INRFormatter.format(block.amount))
                    if !block.accountHint.isEmpty {
                        LabeledContent("Account", value: block.accountHint)
                    }
                }

                Section {
                    HStack {
                        Text("₹")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Deducted Amount", text: $deductedAmountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }

                    if let amt = parsedAmount, amt + 0.01 < block.amount {
                        let released = max(0, block.amount - amt)
                        Label(
                            "Partial allotment: \(INRFormatter.format(released)) will be marked unblocked.",
                            systemImage: "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(.teal)
                    }

                    if !categories.isEmpty {
                        Picker("Expense Category", selection: $categoryName) {
                            ForEach(categories) { category in
                                Label(category.name, systemImage: category.sfSymbol)
                                    .tag(category.name)
                            }
                        }
                    }

                    DatePicker("Deduction Date", selection: $settlementDate, displayedComponents: .date)
                } header: {
                    Text("Allotment Deduction")
                } footer: {
                    Text("Confirms allotment and logs an approved expense for the deducted amount.")
                }
            }
            .navigationTitle("Allotted & Deducted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm") {
                        guard let amount = parsedAmount else { return }
                        MoneyBlockLifecycle.markDeducted(
                            block,
                            deductedAmount: amount,
                            categoryName: categoryName,
                            date: settlementDate,
                            in: modelContext
                        )
                        dismiss()
                    }
                    .disabled(parsedAmount == nil)
                }
            }
        }
    }
}
