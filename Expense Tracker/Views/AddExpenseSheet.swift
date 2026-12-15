import SwiftData
import SwiftUI

struct AddExpenseSheet: View {
    enum EntryMode: String, CaseIterable, Identifiable {
        case pasteMessage = "Paste SMS"
        case manual = "Manual"
        case blockMoney = "Block"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query(sort: \AccountAlias.displayName) private var accountAliases: [AccountAlias]

    @State private var mode: EntryMode

    // Paste SMS fields
    @State private var smsText = ""
    @State private var smsSender = ""
    @State private var isAnalyzing = false
    @State private var ingestionReport: IngestionOutcomeReport?

    // Manual fields
    @State private var amountText = ""
    @State private var merchant = ""
    @State private var categoryName = ExpenseCategory.defaultSeeds.first?.name ?? ExpenseCategory.fallbackCategoryName
    @State private var transactionKind: TransactionKind = .expense
    @State private var paymentMethod: PaymentMethod = .upi
    @State private var accountHint = ""
    @State private var date = Date()
    @State private var notes = ""

    // Block money fields
    @State private var blockTitle = ""
    @State private var blockAmountText = ""
    @State private var selectedPresetAccount = ""
    @State private var blockAccountHint = ""
    @State private var blockMandateRef = ""
    @State private var blockDate = Date()
    @State private var blockNotes = ""

    init(initialMode: EntryMode = .pasteMessage) {
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Entry Mode", selection: $mode) {
                        ForEach(EntryMode.allCases) { entryMode in
                            Text(entryMode.rawValue).tag(entryMode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                switch mode {
                case .pasteMessage:
                    pasteMessageSection
                case .manual:
                    manualEntrySection
                case .blockMoney:
                    blockMoneySection
                }
            }
            .navigationTitle(mode == .blockMoney ? "Block Money" : "Add Expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }

                if mode == .manual {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { saveManualExpense() }
                            .disabled(!canSaveManual)
                    }
                } else if mode == .blockMoney {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { saveManualBlock() }
                            .disabled(!canSaveBlock)
                    }
                }
            }
        }
    }

    // MARK: - Paste SMS Section

    @ViewBuilder
    private var pasteMessageSection: some View {
        Section("Incoming Message") {
            TextField("Sender (Optional, e.g. HDFCBK)", text: $smsSender)
                .textInputAutocapitalization(.characters)

            TextField(
                "Paste bank/UPI SMS here (e.g. Rs.450.00 debited from A/c XX4821 for UPI/SWIGGY...)",
                text: $smsText,
                axis: .vertical
            )
            .lineLimit(4...8)
        }

        Section {
            Button {
                Task { await analyzePastedMessage() }
            } label: {
                HStack {
                    if isAnalyzing {
                        ProgressView()
                            .padding(.trailing, 4)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(isAnalyzing ? "Analyzing Locally..." : "Analyze & Add Expense")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(smsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAnalyzing)
        } footer: {
            Text("Runs the exact same 3-tier decision funnel as iPhone Shortcuts: Pre-Filter -> Saved Rules -> Apple Intelligence.")
        }

        if let report = ingestionReport {
            Section("Result") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(report.outcome.rawValue, systemImage: outcomeIcon(report.outcome))
                        .font(.headline)
                        .foregroundStyle(outcomeColor(report.outcome))

                    Text(report.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text(report.usedAppleIntelligence ? "Processed with Apple Intelligence" : "Processed with local deterministic filter/fallback")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)

                if report.outcome == .loggedApproved
                    || report.outcome == .queuedForApproval
                    || report.outcome == .moneyBlocked
                    || report.outcome == .moneyUnblocked
                    || report.outcome == .moneyBlockDeducted {
                    Button("Done") { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Manual Entry Section

    @ViewBuilder
    private var manualEntrySection: some View {
        Section("INR Details") {
            HStack {
                Text("₹")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Amount in INR", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.title3.weight(.semibold).monospacedDigit())
            }

            TextField("Merchant or Payee", text: $merchant)

            Picker("Category", selection: $categoryName) {
                ForEach(categories) { category in
                    Label(category.name, systemImage: category.sfSymbol)
                        .tag(category.name)
                }
            }

            Picker("Type", selection: $transactionKind) {
                ForEach(TransactionKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }

            Picker("Payment Method", selection: $paymentMethod) {
                ForEach(PaymentMethod.allCases) { method in
                    Text(method.displayName).tag(method)
                }
            }

            TextField("Card / Account (Optional, e.g. XX1359)", text: $accountHint)

            DatePicker("Date", selection: $date)
            TextField("Notes (Optional)", text: $notes, axis: .vertical)
                .lineLimit(2...4)
        }
    }

    // MARK: - Block Money Section

    @ViewBuilder
    private var blockMoneySection: some View {
        Section("Blocked Mandate / IPO Details") {
            TextField("IPO or Mandate Name (e.g. Bajaj Housing IPO)", text: $blockTitle)

            HStack {
                Text("₹")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Amount Blocked", text: $blockAmountText)
                    .keyboardType(.decimalPad)
                    .font(.title3.weight(.semibold).monospacedDigit())
            }

            DatePicker("Blocked Date", selection: $blockDate, displayedComponents: .date)
        }

        Section {
            if !accountAliases.isEmpty {
                Picker("Saved Account", selection: $selectedPresetAccount) {
                    Text("Enter Manually Below").tag("")
                    ForEach(accountAliases) { alias in
                        Text("\(alias.displayName) (\(alias.accountKey))")
                            .tag(alias.accountKey)
                    }
                }
            }

            TextField("Account Hint (e.g. XX4821)", text: $blockAccountHint)
                .textInputAutocapitalization(.characters)
        } header: {
            Text("Account Where Funds Are Blocked")
        } footer: {
            Text("Blocked funds do not count as spend unless allotted and deducted later.")
        }

        Section("Optional Details") {
            TextField("Mandate / UMN Reference", text: $blockMandateRef)
            TextField("Notes", text: $blockNotes, axis: .vertical)
                .lineLimit(2...4)
        }
    }

    // MARK: - Actions & Validation

    private var canSaveManual: Bool {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return false }
        return !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSaveBlock: Bool {
        let cleaned = blockAmountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return false }
        return !blockTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var resolvedBlockAccountHint: String {
        let manual = AccountKeyNormalizer.normalize(blockAccountHint)
        if !manual.isEmpty { return manual }
        return AccountKeyNormalizer.normalize(selectedPresetAccount)
    }

    private func analyzePastedMessage() async {
        isAnalyzing = true
        let report = await MessageIngestionCoordinator.ingest(
            message: smsText,
            sender: smsSender,
            source: .pastedMessage,
            date: Date(),
            in: modelContext,
            recordStats: false
        )
        ingestionReport = report
        isAnalyzing = false
    }

    private func saveManualExpense() {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(cleaned), amount > 0 else { return }

        let expense = Expense(
            amount: amount,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            transactionKind: transactionKind,
            paymentMethod: paymentMethod,
            accountHint: AccountKeyNormalizer.normalize(accountHint),
            categoryName: categoryName,
            confidence: .high,
            confidenceReason: "Entered manually",
            approvalStatus: .approved,
            source: .manual,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(expense)
        MessageIngestionCoordinator.reconcileLinks(for: expense, in: modelContext)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }

    private func saveManualBlock() {
        let cleaned = blockAmountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(cleaned), amount > 0 else { return }

        let block = MoneyBlock(
            title: blockTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: amount,
            accountHint: resolvedBlockAccountHint,
            mandateReference: blockMandateRef.trimmingCharacters(in: .whitespacesAndNewlines),
            status: .blocked,
            blockedAt: blockDate,
            source: .manual,
            notes: blockNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(block)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }

    private func outcomeIcon(_ outcome: AutomationOutcome) -> String {
        switch outcome {
        case .loggedApproved: return "checkmark.circle.fill"
        case .queuedForApproval: return "exclamationmark.triangle.fill"
        case .moneyBlocked: return "lock.fill"
        case .moneyUnblocked: return "lock.open.fill"
        case .moneyBlockDeducted: return "checkmark.seal.fill"
        case .ignoredNonTransaction, .ignoredByRule: return "nosign"
        case .selfTransferCancelled: return "arrow.left.arrow.right.circle.fill"
        case .skippedDuplicate: return "doc.on.doc.fill"
        }
    }

    private func outcomeColor(_ outcome: AutomationOutcome) -> Color {
        switch outcome {
        case .loggedApproved: return .green
        case .queuedForApproval: return .orange
        case .moneyBlocked: return .indigo
        case .moneyUnblocked: return .teal
        case .moneyBlockDeducted: return .green
        case .ignoredNonTransaction, .ignoredByRule: return .secondary
        case .selfTransferCancelled: return .purple
        case .skippedDuplicate: return .blue
        }
    }
}

