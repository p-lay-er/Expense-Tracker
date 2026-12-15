import SwiftData
import SwiftUI

struct ExpenseDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query private var accountAliases: [AccountAlias]
    @Query(sort: \Expense.date, order: .reverse) private var allExpenses: [Expense]

    @Bindable var expense: Expense

    @State private var originalCategoryName: String
    @State private var amountText: String
    @State private var showingRuleEditor = false
    @State private var showingIgnoreRuleEditor = false
    @State private var showingAccountEditor = false
    @State private var showingMerchantAliasEditor = false
    @State private var ruleToastMessage: String?
    @State private var isDeleted = false
    @State private var pendingDeleteAfterIgnoreRule = false

    init(expense: Expense) {
        self.expense = expense
        _originalCategoryName = State(initialValue: expense.categoryName)
        _amountText = State(initialValue: String(format: "%.2f", expense.amount).replacingOccurrences(of: ".00", with: ""))
    }

    private var linkedExpense: Expense? {
        guard let linkedID = expense.linkedTransactionID else { return nil }
        return allExpenses.first { $0.id == linkedID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !isDeleted {
                    Form {
                        if expense.isPendingApproval {
                            Section {
                                HStack(spacing: 12) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Needs Category Approval")
                                            .font(.subheadline.weight(.semibold))
                                        if !expense.confidenceReason.isEmpty {
                                            Text(expense.confidenceReason)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }

                                Button {
                                    expense.approvalStatus = .approved
                                    try? modelContext.save()
                                    WidgetSnapshotStore.refresh(from: modelContext)
                                } label: {
                                    Label("Approve Transaction", systemImage: "checkmark.circle.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                            }
                        }

                        if let linkedExpense {
                            Section(expense.isInternalTransfer ? "Linked Self-Transfer / Bill Payment" : "Linked Refund / Reversal") {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(linkedExpense.merchant)
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(INRFormatter.formatSigned(linkedExpense.amount, kind: linkedExpense.transactionKind))
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                    }
                                    Text("\(linkedExpense.transactionKind.displayName) • \(linkedExpense.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if expense.isInternalTransfer {
                            Section {
                                Label("Excluded from net monthly spend as an internal transfer / bill payment.", systemImage: "arrow.left.arrow.right.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Section("Transaction Details (INR)") {
                            HStack {
                                Text("₹")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                TextField("Amount", text: $amountText)
                                    .keyboardType(.decimalPad)
                                    .font(.title3.weight(.semibold).monospacedDigit())
                            }

                            TextField("Merchant / Payee", text: $expense.merchant)

                            Picker("Category", selection: $expense.categoryName) {
                                ForEach(categories) { category in
                                    Label(category.name, systemImage: category.sfSymbol)
                                        .tag(category.name)
                                }
                            }

                            Picker("Type", selection: $expense.transactionKind) {
                                ForEach(TransactionKind.allCases) { kind in
                                    Text(kind.displayName).tag(kind)
                                }
                            }

                            Picker("Payment Method", selection: $expense.paymentMethod) {
                                ForEach(PaymentMethod.allCases) { method in
                                    Text(method.displayName).tag(method)
                                }
                            }

                            DatePicker("Date", selection: $expense.date)
                        }

                        if !expense.upiVpa.isEmpty || (!expense.rawMerchant.isEmpty && expense.rawMerchant != expense.merchant) {
                            Section("Detected Merchant & VPA Identity") {
                                if !expense.upiVpa.isEmpty {
                                    LabeledContent("UPI VPA", value: expense.upiVpa)
                                }
                                if !expense.rawMerchant.isEmpty {
                                    LabeledContent("Raw Merchant", value: expense.rawMerchant)
                                }
                                Button {
                                    showingMerchantAliasEditor = true
                                } label: {
                                    Label("Save VPA / Merchant Alias", systemImage: "person.text.rectangle")
                                }
                            }
                        }

                        if expense.categoryName != originalCategoryName && !expense.rawMessage.isEmpty {
                            Section {
                                Button {
                                    showingRuleEditor = true
                                } label: {
                                    Label(
                                        "Always classify similar messages as \(expense.categoryName)",
                                        systemImage: "wand.and.stars"
                                    )
                                }
                            } footer: {
                                Text("You changed the category from \(originalCategoryName) to \(expense.categoryName). Save a rule so future similar messages are categorized automatically.")
                            }
                        }

                        if !expense.rawMessage.isEmpty {
                            Section(expense.source == .ocrScreenshot ? "Recognized Receipt Text" : "Original Message") {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        if !expense.sender.isEmpty {
                                            Label(expense.sender, systemImage: expense.source == .ocrScreenshot ? "doc.viewfinder" : "message.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        ConfidenceBadge(confidence: expense.confidence)
                                    }

                                    Text(expense.rawMessage)
                                        .font(.callout)
                                        .textSelection(.enabled)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                                    if !expense.confidenceReason.isEmpty {
                                        Text(expense.confidenceReason)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Button {
                                    showingRuleEditor = true
                                } label: {
                                    Label("Customize Detection Rule for Similar Messages", systemImage: "slider.horizontal.3")
                                }

                                Button(role: .destructive) {
                                    showingIgnoreRuleEditor = true
                                } label: {
                                    Label("Not a Transaction & Ignore Similar Messages", systemImage: "nosign")
                                }
                            }
                        }

                        Section("Card / Account & Notes") {
                            TextField("Card / Account Hint (e.g. XX1359)", text: $expense.accountHint)

                            let normalizedAccountKey = AccountKeyNormalizer.normalize(expense.accountHint)
                            if !normalizedAccountKey.isEmpty {
                                let aliasLookup = AccountKeyNormalizer.aliasDictionary(from: accountAliases)
                                let matchedAlias = AccountKeyNormalizer.alias(for: normalizedAccountKey, in: aliasLookup)

                                HStack {
                                    Label(
                                        matchedAlias?.displayName.isEmpty == false
                                            ? "\(matchedAlias!.displayName) (\(normalizedAccountKey))"
                                            : "Account \(normalizedAccountKey)",
                                        systemImage: matchedAlias?.kind.sfSymbol ?? "creditcard"
                                    )
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)

                                    Spacer()

                                    Button(matchedAlias == nil ? "Name Account" : "Edit Name") {
                                        expense.accountHint = normalizedAccountKey
                                        showingAccountEditor = true
                                    }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            TextField("Notes", text: $expense.notes, axis: .vertical)
                                .lineLimit(2...4)
                        }

                        if let ruleToastMessage {
                            Section {
                                Label(ruleToastMessage, systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }

                        Section {
                            Button(role: .destructive) {
                                deleteExpenseAndDismiss()
                            } label: {
                                Label("Delete Transaction", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        commitEdits()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingRuleEditor) {
                let draft = RuleEngine.suggestDraft(from: expense, newCategoryName: expense.categoryName)
                RuleEditorSheet(
                    draftName: draft.name,
                    draftAction: .categorize,
                    draftMatchType: draft.matchType,
                    draftPattern: draft.pattern,
                    draftMerchant: draft.normalizedMerchant,
                    draftCategoryName: draft.targetCategoryName,
                    draftKind: draft.targetKind
                ) { rule, updatedCount in
                    expense.matchedRuleID = rule.id
                    expense.approvalStatus = .approved
                    originalCategoryName = expense.categoryName
                    try? modelContext.save()
                    WidgetSnapshotStore.refresh(from: modelContext)
                    ruleToastMessage = updatedCount > 1
                        ? "Rule saved and applied to \(updatedCount) matching messages."
                        : "Rule saved for future similar messages."
                }
            }
            .sheet(isPresented: $showingIgnoreRuleEditor, onDismiss: {
                if pendingDeleteAfterIgnoreRule {
                    pendingDeleteAfterIgnoreRule = false
                    deleteExpenseAndDismiss()
                }
            }) {
                let fallbackPattern = expense.sender.isEmpty
                    ? String(expense.rawMessage.prefix(24))
                    : expense.sender
                let matchType: RuleMatchType = expense.sender.isEmpty ? .messageContains : .senderEquals
                RuleEditorSheet(
                    draftName: "Ignore \(fallbackPattern)",
                    draftAction: .ignore,
                    draftMatchType: matchType,
                    draftPattern: fallbackPattern,
                    applyRetroactivelyByDefault: false
                ) { _, _ in
                    pendingDeleteAfterIgnoreRule = true
                }
            }
            .sheet(isPresented: $showingAccountEditor) {
                let normalizedKey = AccountKeyNormalizer.normalize(expense.accountHint)
                if !normalizedKey.isEmpty {
                    AccountAliasEditorSheet(normalizedKey: normalizedKey)
                }
            }
            .sheet(isPresented: $showingMerchantAliasEditor) {
                let pattern = !expense.upiVpa.isEmpty ? expense.upiVpa : (expense.rawMerchant.isEmpty ? expense.merchant : expense.rawMerchant)
                MerchantAliasEditorSheet(
                    existingAlias: nil,
                    initialPattern: pattern,
                    initialMerchant: expense.merchant,
                    initialCategory: expense.categoryName,
                    categories: categories.map(\.name)
                )
            }
        }
    }

    private func deleteExpenseAndDismiss() {
        guard !isDeleted else { return }
        isDeleted = true
        modelContext.delete(expense)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }

    private func commitEdits() {
        guard !isDeleted else { return }
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsedAmount = Double(cleaned), parsedAmount > 0 {
            expense.amount = parsedAmount
        }
        if expense.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            expense.merchant = "Unknown Merchant"
        }
        expense.accountHint = AccountKeyNormalizer.normalize(expense.accountHint)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
    }
}
