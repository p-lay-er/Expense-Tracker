import SwiftData
import SwiftUI

struct ApprovalQueueView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<Expense> { $0.approvalStatusRaw == "pendingApproval" },
        sort: \Expense.date,
        order: .reverse
    ) private var pendingExpenses: [Expense]

    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @State private var selectedExpenseForDetail: Expense?
    @State private var expenseForIgnoreRule: Expense?

    var body: some View {
        Group {
            if pendingExpenses.isEmpty {
                ContentUnavailableView(
                    "All Caught Up",
                    systemImage: "checkmark.seal.fill",
                    description: Text("Low-confidence messages from Apple Intelligence will appear here for quick category confirmation.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(pendingExpenses) { expense in
                            ApprovalCardView(
                                expense: expense,
                                categories: categories,
                                onApprove: { chosenCategory, saveRule in
                                    approve(expense: expense, categoryName: chosenCategory, createRule: saveRule)
                                },
                                onMarkNotTransaction: {
                                    expenseForIgnoreRule = expense
                                },
                                onOpenDetail: {
                                    selectedExpenseForDetail = expense
                                }
                            )
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Needs Approval")
        .sheet(item: $selectedExpenseForDetail) { expense in
            ExpenseDetailSheet(expense: expense)
        }
        .confirmationDialog(
            "Not a Transaction?",
            isPresented: Binding(
                get: { expenseForIgnoreRule != nil },
                set: { if !$0 { expenseForIgnoreRule = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = expenseForIgnoreRule {
                Button("Remove & Ignore Similar Future Messages", role: .destructive) {
                    ignoreAndDelete(target, createIgnoreRule: true)
                }
                Button("Just Remove This Message", role: .destructive) {
                    ignoreAndDelete(target, createIgnoreRule: false)
                }
                Button("Cancel", role: .cancel) {
                    expenseForIgnoreRule = nil
                }
            }
        } message: {
            Text("You can delete this entry alone or teach the app to automatically ignore similar messages in the future.")
        }
    }

    private func approve(expense: Expense, categoryName: String, createRule: Bool) {
        expense.categoryName = categoryName
        expense.approvalStatus = .approved

        if createRule {
            let draft = RuleEngine.suggestDraft(from: expense, newCategoryName: categoryName)
            let rule = MessageRule(
                name: draft.name,
                matchType: draft.matchType,
                pattern: draft.pattern,
                action: .categorize,
                normalizedMerchant: draft.normalizedMerchant,
                targetCategoryName: categoryName,
                targetKind: expense.transactionKind,
                priority: 20,
                hitCount: 1
            )
            modelContext.insert(rule)
            expense.matchedRuleID = rule.id
        }

        try? modelContext.save()
    }

    private func ignoreAndDelete(_ expense: Expense, createIgnoreRule: Bool) {
        if createIgnoreRule {
            let pattern = expense.sender.isEmpty
                ? String(expense.rawMessage.prefix(24)).trimmingCharacters(in: .whitespacesAndNewlines)
                : expense.sender
            let matchType: RuleMatchType = expense.sender.isEmpty ? .messageContains : .senderEquals
            if !pattern.isEmpty {
                let rule = MessageRule(
                    name: "Ignore \(pattern)",
                    matchType: matchType,
                    pattern: pattern,
                    action: .ignore,
                    priority: 30
                )
                modelContext.insert(rule)
            }
        }
        modelContext.delete(expense)
        try? modelContext.save()
        expenseForIgnoreRule = nil
    }
}

private struct ApprovalCardView: View {
    let expense: Expense
    let categories: [ExpenseCategory]
    let onApprove: (String, Bool) -> Void
    let onMarkNotTransaction: () -> Void
    let onOpenDetail: () -> Void

    @State private var selectedCategory: String
    @State private var saveRuleForFuture = true

    init(
        expense: Expense,
        categories: [ExpenseCategory],
        onApprove: @escaping (String, Bool) -> Void,
        onMarkNotTransaction: @escaping () -> Void,
        onOpenDetail: @escaping () -> Void
    ) {
        self.expense = expense
        self.categories = categories
        self.onApprove = onApprove
        self.onMarkNotTransaction = onMarkNotTransaction
        self.onOpenDetail = onOpenDetail
        _selectedCategory = State(initialValue: expense.categoryName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(expense.merchant)
                        .font(.headline)
                    HStack(spacing: 6) {
                        Label(expense.paymentMethod.displayName, systemImage: expense.paymentMethod.sfSymbol)
                        if !expense.accountHint.isEmpty {
                            Text("• \(expense.accountHint)")
                        }
                        if !expense.sender.isEmpty {
                            Text("• \(expense.sender)")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Text(INRFormatter.formatSigned(expense.amount, kind: expense.transactionKind))
                    .font(.title3.weight(.bold).monospacedDigit())
            }

            if !expense.rawMessage.isEmpty {
                Text(expense.rawMessage)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            }

            HStack(spacing: 6) {
                ConfidenceBadge(confidence: expense.confidence)
                if !expense.confidenceReason.isEmpty {
                    Text(expense.confidenceReason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Select Category")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories) { category in
                            let isSelected = selectedCategory == category.name
                            Button {
                                selectedCategory = category.name
                            } label: {
                                Label(category.name, systemImage: category.sfSymbol)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        isSelected
                                            ? category.color.opacity(0.24)
                                            : Color.secondary.opacity(0.10),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelected ? category.color : .clear, lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Toggle("Apply to similar future messages", isOn: $saveRuleForFuture)
                .font(.caption)

            HStack(spacing: 10) {
                Button(role: .destructive) {
                    onMarkNotTransaction()
                } label: {
                    Text("Not a Txn")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    onOpenDetail()
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Edit Details")

                Button {
                    onApprove(selectedCategory, saveRuleForFuture)
                } label: {
                    Label("Approve", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}
