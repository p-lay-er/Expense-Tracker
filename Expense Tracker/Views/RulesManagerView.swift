import SwiftData
import SwiftUI

struct RulesManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(
        sort: [
            SortDescriptor(\MessageRule.priority, order: .reverse),
            SortDescriptor(\MessageRule.createdAt, order: .reverse)
        ]
    ) private var rules: [MessageRule]

    @State private var showingNewRule = false
    @State private var editingRule: MessageRule?

    var body: some View {
        List {
            ForEach(rules) { rule in
                Button {
                    editingRule = rule
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: rule.action == .ignore ? "nosign" : "wand.and.stars")
                            .foregroundStyle(rule.action == .ignore ? .red : .accentColor)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rule.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)

                                if !rule.isEnabled {
                                    Text("Paused")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                }
                            }

                            Text("\(rule.matchType.displayName): \"\(rule.pattern)\"")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 8) {
                                Text(rule.action == .ignore ? "Action: Ignore" : "Category: \(rule.targetCategoryName)")
                                Text("•")
                                Text("Matches: \(rule.hitCount)")
                            }
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        }

                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        modelContext.delete(rule)
                        try? modelContext.save()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    Button {
                        rule.isEnabled.toggle()
                        try? modelContext.save()
                    } label: {
                        Label(rule.isEnabled ? "Pause" : "Enable", systemImage: rule.isEnabled ? "pause" : "play")
                    }
                    .tint(.orange)
                }
            }
        }
        .overlay {
            if rules.isEmpty {
                ContentUnavailableView {
                    Label("No Message Rules Yet", systemImage: "wand.and.stars")
                } description: {
                    Text("Whenever you change an expense's category or mark a message as 'Not a Transaction', you can save a rule here so future similar messages are handled automatically.")
                } actions: {
                    Button("Create Rule") {
                        showingNewRule = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Message Rules")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewRule = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingNewRule) {
            RuleEditorSheet()
        }
        .sheet(item: $editingRule) { rule in
            RuleEditorSheet(existingRule: rule)
        }
    }
}
