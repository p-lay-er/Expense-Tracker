import SwiftData
import SwiftUI

struct CategoriesManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @AppStorage(AppGroupDefaults.monthlyBudgetKey, store: AppGroupDefaults.shared)
    private var monthlyOverallBudget: Double = 40000

    @State private var showingAddCategory = false
    @State private var editingCategory: ExpenseCategory?

    var body: some View {
        List {
            Section("Overall Monthly Budget (INR)") {
                HStack {
                    Text("Monthly Limit")
                    Spacer()
                    TextField(
                        "Budget",
                        value: $monthlyOverallBudget,
                        format: .number.precision(.fractionLength(0))
                    )
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 120)
                }
            }

            Section("Categories & Category Budgets") {
                ForEach(categories) { category in
                    Button {
                        editingCategory = category
                    } label: {
                        HStack(spacing: 12) {
                            CategoryIconBadge(category: category, fallbackName: category.name, size: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)

                                if category.monthlyBudget > 0 {
                                    Text("Budget: \(INRFormatter.format(category.monthlyBudget))/mo")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("No budget cap")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        if !category.isSystem {
                            Button(role: .destructive) {
                                modelContext.delete(category)
                                try? modelContext.save()
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Categories & Budgets")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddCategory = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingAddCategory) {
            CategoryEditSheet(existingCategory: nil, nextSortOrder: categories.count)
        }
        .sheet(item: $editingCategory) { category in
            CategoryEditSheet(existingCategory: category, nextSortOrder: categories.count)
        }
    }
}

private struct CategoryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingCategory: ExpenseCategory?
    let nextSortOrder: Int

    @State private var name: String
    @State private var sfSymbol: String
    @State private var colorHex: String
    @State private var budgetText: String

    private let symbolOptions = [
        "fork.knife", "basket.fill", "car.fill", "bolt.fill", "bag.fill",
        "repeat.circle.fill", "cross.case.fill", "ticket.fill", "airplane",
        "house.fill", "gift.fill", "book.fill", "pawprint.fill", "dumbbell.fill",
        "arrow.left.arrow.right.circle.fill"
    ]

    private let colorOptions = [
        "#F97316", "#22C55E", "#3B82F6", "#EAB308", "#EC4899",
        "#8B5CF6", "#EF4444", "#06B6D4", "#6366F1", "#64748B"
    ]

    init(existingCategory: ExpenseCategory?, nextSortOrder: Int) {
        self.existingCategory = existingCategory
        self.nextSortOrder = nextSortOrder

        _name = State(initialValue: existingCategory?.name ?? "")
        _sfSymbol = State(initialValue: existingCategory?.sfSymbol ?? "tag.fill")
        _colorHex = State(initialValue: existingCategory?.colorHex ?? "#3B82F6")
        let budget = existingCategory?.monthlyBudget ?? 0
        _budgetText = State(initialValue: budget > 0 ? String(Int(budget)) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Category") {
                    TextField("Category Name", text: $name)
                        .disabled(existingCategory?.isSystem == true)

                    HStack {
                        Text("₹")
                            .foregroundStyle(.secondary)
                        TextField("Monthly Budget (Optional)", text: $budgetText)
                            .keyboardType(.numberPad)
                    }
                }

                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                        ForEach(symbolOptions, id: \.self) { symbol in
                            Button {
                                sfSymbol = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.headline)
                                    .frame(width: 40, height: 40)
                                    .background(
                                        sfSymbol == symbol
                                            ? Color(hex: colorHex).opacity(0.24)
                                            : Color.secondary.opacity(0.10),
                                        in: Circle()
                                    )
                                    .foregroundStyle(sfSymbol == symbol ? Color(hex: colorHex) : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38))], spacing: 10) {
                        ForEach(colorOptions, id: \.self) { hex in
                            Button {
                                colorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if colorHex == hex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(existingCategory == nil ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let budget = Double(budgetText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        if let existingCategory {
            existingCategory.sfSymbol = sfSymbol
            existingCategory.colorHex = colorHex
            existingCategory.monthlyBudget = max(0, budget)
            if !existingCategory.isSystem {
                existingCategory.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else {
            let category = ExpenseCategory(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                sfSymbol: sfSymbol,
                colorHex: colorHex,
                monthlyBudget: max(0, budget),
                sortOrder: nextSortOrder,
                isSystem: false
            )
            modelContext.insert(category)
        }
        try? modelContext.save()
        dismiss()
    }
}
