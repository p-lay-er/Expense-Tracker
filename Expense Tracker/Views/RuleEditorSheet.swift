import SwiftData
import SwiftUI

struct RuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    let existingRule: MessageRule?
    let onSaved: ((MessageRule, Int) -> Void)?

    @State private var name: String
    @State private var action: RuleAction
    @State private var matchType: RuleMatchType
    @State private var pattern: String
    @State private var normalizedMerchant: String
    @State private var targetCategoryName: String
    @State private var targetKind: TransactionKind
    @State private var priority: Int
    @State private var isEnabled: Bool
    @State private var applyRetroactively: Bool

    init(
        existingRule: MessageRule? = nil,
        draftName: String = "",
        draftAction: RuleAction = .categorize,
        draftMatchType: RuleMatchType = .merchantContains,
        draftPattern: String = "",
        draftMerchant: String = "",
        draftCategoryName: String = ExpenseCategory.fallbackCategoryName,
        draftKind: TransactionKind = .expense,
        applyRetroactivelyByDefault: Bool = true,
        onSaved: ((MessageRule, Int) -> Void)? = nil
    ) {
        self.existingRule = existingRule
        self.onSaved = onSaved

        _name = State(initialValue: existingRule?.name ?? draftName)
        _action = State(initialValue: existingRule?.action ?? draftAction)
        _matchType = State(initialValue: existingRule?.matchType ?? draftMatchType)
        _pattern = State(initialValue: existingRule?.pattern ?? draftPattern)
        _normalizedMerchant = State(initialValue: existingRule?.normalizedMerchant ?? draftMerchant)
        _targetCategoryName = State(initialValue: existingRule?.targetCategoryName ?? draftCategoryName)
        _targetKind = State(initialValue: existingRule?.targetKind ?? draftKind)
        _priority = State(initialValue: existingRule?.priority ?? 20)
        _isEnabled = State(initialValue: existingRule?.isEnabled ?? true)
        _applyRetroactively = State(initialValue: applyRetroactivelyByDefault)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Rule Condition") {
                    TextField("Rule Name (e.g. Swiggy Orders)", text: $name)

                    Picker("Match On", selection: $matchType) {
                        ForEach(RuleMatchType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }

                    TextField("Text / Keyword / Sender to match", text: $pattern)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Action When Matched") {
                    Picker("Rule Action", selection: $action) {
                        ForEach(RuleAction.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }

                    if action == .categorize {
                        Picker("Assign Category", selection: $targetCategoryName) {
                            ForEach(categories) { category in
                                Text(category.name).tag(category.name)
                            }
                        }

                        Picker("Transaction Type", selection: $targetKind) {
                            ForEach(TransactionKind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }

                        TextField("Clean Merchant Name (Optional)", text: $normalizedMerchant)
                    }
                }

                Section("Options") {
                    Stepper("Priority: \(priority)", value: $priority, in: 1...100)
                    Toggle("Rule Enabled", isOn: $isEnabled)

                    if action == .categorize {
                        Toggle("Update matching past transactions", isOn: $applyRetroactively)
                    }
                }
            }
            .navigationTitle(existingRule == nil ? "New Message Rule" : "Edit Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveRule() }
                        .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func saveRule() {
        let cleanPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty
            ? (action == .ignore ? "Ignore: \(cleanPattern)" : "\(cleanPattern) -> \(targetCategoryName)")
            : cleanName

        let rule: MessageRule
        if let existingRule {
            existingRule.name = finalName
            existingRule.action = action
            existingRule.matchType = matchType
            existingRule.pattern = cleanPattern
            existingRule.normalizedMerchant = normalizedMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
            existingRule.targetCategoryName = targetCategoryName
            existingRule.targetKind = targetKind
            existingRule.priority = priority
            existingRule.isEnabled = isEnabled
            rule = existingRule
        } else {
            let newRule = MessageRule(
                name: finalName,
                matchType: matchType,
                pattern: cleanPattern,
                action: action,
                normalizedMerchant: normalizedMerchant.trimmingCharacters(in: .whitespacesAndNewlines),
                targetCategoryName: targetCategoryName,
                targetKind: targetKind,
                priority: priority,
                isEnabled: isEnabled
            )
            modelContext.insert(newRule)
            rule = newRule
        }

        try? modelContext.save()

        var updatedCount = 0
        if applyRetroactively && action == .categorize && isEnabled {
            updatedCount = RuleEngine.applyRuleRetroactively(rule, in: modelContext)
        }

        onSaved?(rule, updatedCount)
        dismiss()
    }
}
