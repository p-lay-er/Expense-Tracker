import SwiftData
import SwiftUI

struct MerchantAliasesManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \MerchantAlias.normalizedName) private var aliases: [MerchantAlias]
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @State private var searchText = ""
    @State private var showingEditor = false
    @State private var editingAlias: MerchantAlias?

    private var customAliases: [MerchantAlias] {
        filteredAliases.filter { !$0.isSeed }
    }

    private var seedAliases: [MerchantAlias] {
        filteredAliases.filter(\.isSeed)
    }

    private var filteredAliases: [MerchantAlias] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return aliases }
        return aliases.filter {
            $0.pattern.localizedCaseInsensitiveContains(needle)
                || $0.normalizedName.localizedCaseInsensitiveContains(needle)
                || $0.defaultCategoryName.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        List {
            if !customAliases.isEmpty {
                Section("Your Custom Aliases (\(customAliases.count))") {
                    ForEach(customAliases) { alias in
                        aliasRow(alias)
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            modelContext.delete(customAliases[idx])
                        }
                        try? modelContext.save()
                    }
                }
            }

            Section("Built-in Indian UPI & Merchant Dictionary (\(seedAliases.count))") {
                ForEach(seedAliases) { alias in
                    aliasRow(alias)
                }
            }
        }
        .navigationTitle("Merchant & VPA Aliases")
        .searchable(text: $searchText, prompt: "Search VPA, pattern, or merchant")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editingAlias = nil
                    showingEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Merchant Alias")
            }
        }
        .sheet(isPresented: $showingEditor) {
            MerchantAliasEditorSheet(
                existingAlias: nil,
                categories: categories.map(\.name)
            )
        }
        .sheet(item: $editingAlias) { alias in
            MerchantAliasEditorSheet(
                existingAlias: alias,
                categories: categories.map(\.name)
            )
        }
    }

    private func aliasRow(_ alias: MerchantAlias) -> some View {
        Button {
            editingAlias = alias
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(alias.normalizedName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Matches: \(alias.pattern)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if !alias.defaultCategoryName.isEmpty {
                    Text(alias.defaultCategoryName)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct MerchantAliasEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let existingAlias: MerchantAlias?
    let categories: [String]

    @State private var pattern: String
    @State private var normalizedName: String
    @State private var defaultCategoryName: String

    init(
        existingAlias: MerchantAlias?,
        initialPattern: String = "",
        initialMerchant: String = "",
        initialCategory: String = "",
        categories: [String]
    ) {
        self.existingAlias = existingAlias
        self.categories = categories
        _pattern = State(initialValue: existingAlias?.pattern ?? initialPattern)
        _normalizedName = State(initialValue: existingAlias?.normalizedName ?? initialMerchant)
        _defaultCategoryName = State(initialValue: existingAlias?.defaultCategoryName ?? initialCategory)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("UPI VPA or Raw Merchant Pattern") {
                    TextField("e.g. swiggyupi@axb or paytmqr", text: $pattern)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Normalized Display Details") {
                    TextField("Clean Merchant Name (e.g. Swiggy)", text: $normalizedName)

                    Picker("Default Category", selection: $defaultCategoryName) {
                        Text("Auto / None").tag("")
                        ForEach(categories, id: \.self) { category in
                            Text(category).tag(category)
                        }
                    }
                }

                if let existingAlias, !existingAlias.isSeed {
                    Section {
                        Button("Delete Alias", role: .destructive) {
                            modelContext.delete(existingAlias)
                            try? modelContext.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(existingAlias == nil ? "New Merchant Alias" : "Edit Alias")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(
                            pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || normalizedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                }
            }
        }
    }

    private func save() {
        let cleanPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanName = normalizedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPattern.isEmpty, !cleanName.isEmpty else { return }

        if let existingAlias {
            existingAlias.pattern = cleanPattern
            existingAlias.normalizedName = cleanName
            existingAlias.defaultCategoryName = defaultCategoryName
            existingAlias.isSeed = false
        } else {
            let created = MerchantAlias(
                pattern: cleanPattern,
                normalizedName: cleanName,
                defaultCategoryName: defaultCategoryName,
                isSeed: false
            )
            modelContext.insert(created)
        }

        try? modelContext.save()
        dismiss()
    }
}
