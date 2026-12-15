import SwiftData
import SwiftUI

struct TransactionsView: View {
    enum FilterOption: String, CaseIterable, Identifiable {
        case all = "All"
        case needsApproval = "Needs Approval"
        case expenses = "Expenses"
        case refundsAndIncome = "Refunds & Income"
        case transfers = "Transfers"
        case upi = "UPI"
        case card = "Card"

        var id: String { rawValue }
    }

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]
    @Query private var accountAliases: [AccountAlias]

    @State private var searchText = ""
    @State private var selectedFilter: FilterOption = .all
    @State private var selectedCategoryFilter: String = "All Categories"
    @State private var selectedExpense: Expense?
    @State private var showingAddExpense = false
    @State private var showingExportSheet = false

    private var categoryLookup: [String: ExpenseCategory] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0) })
    }

    private var aliasLookup: [String: AccountAlias] {
        AccountKeyNormalizer.aliasDictionary(from: accountAliases)
    }

    private var filteredExpenses: [Expense] {
        expenses.filter { expense in
            switch selectedFilter {
            case .all:
                break
            case .needsApproval:
                guard expense.isPendingApproval else { return false }
            case .expenses:
                guard expense.transactionKind == .expense else { return false }
            case .refundsAndIncome:
                guard expense.transactionKind == .refund || expense.transactionKind == .income else { return false }
            case .transfers:
                guard expense.transactionKind == .internalTransfer else { return false }
            case .upi:
                guard expense.paymentMethod == .upi else { return false }
            case .card:
                guard expense.paymentMethod == .creditCard || expense.paymentMethod == .debitCard else { return false }
            }

            if selectedCategoryFilter != "All Categories", expense.categoryName != selectedCategoryFilter {
                return false
            }

            let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSearch.isEmpty else { return true }
            let alias = AccountKeyNormalizer.alias(for: expense.accountHint, in: aliasLookup)
            return expense.merchant.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.rawMerchant.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.upiVpa.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.categoryName.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.rawMessage.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.sender.localizedCaseInsensitiveContains(trimmedSearch)
                || expense.accountHint.localizedCaseInsensitiveContains(trimmedSearch)
                || AccountKeyNormalizer.matches(expense.accountHint, trimmedSearch)
                || (alias?.displayName.localizedCaseInsensitiveContains(trimmedSearch) ?? false)
                || (alias?.bankOrIssuer.localizedCaseInsensitiveContains(trimmedSearch) ?? false)
        }
    }

    private var groupedByDay: [(day: Date, items: [Expense])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredExpenses) { expense in
            calendar.startOfDay(for: expense.date)
        }
        return grouped
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, items: $0.value) }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar

            if filteredExpenses.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List {
                    ForEach(groupedByDay, id: \.day) { section in
                        Section(sectionTitle(for: section.day)) {
                            ForEach(section.items) { expense in
                                Button {
                                    selectedExpense = expense
                                } label: {
                                    ExpenseRowView(
                                        expense: expense,
                                        category: categoryLookup[expense.categoryName],
                                        accountDisplayName: AccountKeyNormalizer.alias(for: expense.accountHint, in: aliasLookup)?.displayName
                                    )
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        modelContext.delete(expense)
                                        try? modelContext.save()
                                        WidgetSnapshotStore.refresh(from: modelContext)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if expense.isPendingApproval {
                                        Button {
                                            expense.approvalStatus = .approved
                                            try? modelContext.save()
                                            WidgetSnapshotStore.refresh(from: modelContext)
                                        } label: {
                                            Label("Approve", systemImage: "checkmark")
                                        }
                                        .tint(.green)
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Transactions")
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search merchant, VPA, SMS, or card"
        )
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("All Categories") {
                        selectedCategoryFilter = "All Categories"
                    }
                    Divider()
                    ForEach(categories) { category in
                        Button {
                            selectedCategoryFilter = category.name
                        } label: {
                            Label(category.name, systemImage: category.sfSymbol)
                        }
                    }
                } label: {
                    Label(
                        selectedCategoryFilter == "All Categories" ? "Category" : selectedCategoryFilter,
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingExportSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export Transactions")

                Button {
                    showingAddExpense = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Expense")
            }
        }
        .sheet(item: $selectedExpense) { expense in
            ExpenseDetailSheet(expense: expense)
        }
        .sheet(isPresented: $showingAddExpense) {
            AddExpenseSheet()
        }
        .sheet(isPresented: $showingExportSheet) {
            ExportDataSheet()
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FilterOption.allCases) { option in
                    let isSelected = selectedFilter == option
                    Button {
                        selectedFilter = option
                    } label: {
                        Text(option.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.accentColor : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    private func sectionTitle(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) {
            return "Today"
        } else if calendar.isDateInYesterday(day) {
            return "Yesterday"
        } else {
            return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        }
    }
}
