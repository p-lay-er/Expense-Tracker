import AppIntents
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Query private var rules: [MessageRule]
    @Query private var categories: [ExpenseCategory]
    @Query private var accountAliases: [AccountAlias]
    @Query private var merchantAliases: [MerchantAlias]
    @Query private var moneyBlocks: [MoneyBlock]

    @State private var totalChecked = AutomationStats.shared.totalChecked
    @State private var totalLogged = AutomationStats.shared.totalLogged
    @State private var totalIgnored = AutomationStats.shared.totalIgnored
    @State private var lastCheckedAt = AutomationStats.shared.lastCheckedAt
    @State private var lastOutcome = AutomationStats.shared.lastOutcome
    @State private var showingExportSheet = false

    var body: some View {
        List {
            Section("Apple Intelligence Status") {
                HStack(spacing: 12) {
                    Image(systemName: ExpenseParserService.isAppleIntelligenceAvailable ? "apple.intelligence" : "cpu")
                        .font(.title3)
                        .foregroundStyle(ExpenseParserService.isAppleIntelligenceAvailable ? .blue : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ExpenseParserService.availabilityDescription)
                            .font(.subheadline.weight(.medium))
                        Text("All message classification and INR parsing runs 100% locally on your iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Reports & Backup") {
                Button {
                    showingExportSheet = true
                } label: {
                    Label("Export Transactions (.xlsx / .csv)", systemImage: "square.and.arrow.up.on.square")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Forward Every Incoming Text Message")
                        .font(.subheadline.weight(.semibold))

                    Text("""
                    1. Open the Apple Shortcuts app -> Automation tab -> tap +.
                    2. Choose Message.
                    3. Leave Sender empty, type a single space " " in Message Contains, and pick Run Immediately (disable Notify When Run).
                    4. Tap Next -> New Blank Automation -> Add Action -> search Lay's ET -> select "Process Message for Expense".
                    5. Set Message Text to Shortcut Input (Content) and Sender to Shortcut Input (Sender).
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    ShortcutsLink()
                        .padding(.top, 4)
                }
                .padding(.vertical, 4)
            } header: {
                Text("iPhone All-Messages Automation")
            } footer: {
                Text("Non-transaction texts (personal chats, OTPs, promos) are silently discarded in the background and are never saved.")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Get Current Month Spend")
                        .font(.subheadline.weight(.semibold))

                    Text("""
                    Create a Shortcut in Apple Shortcuts -> tap + -> Add Action -> search Lay's ET -> select "Get Current Month Spend".
                    Shows your net INR spend starting from the 1st of the current month up to today.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    ShortcutsLink()
                        .padding(.top, 2)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Monthly Spend Shortcut")
            }

            Section("Automation Activity (Privacy-Safe)") {
                LabeledContent("Messages Checked", value: "\(totalChecked)")
                LabeledContent("Transactions Logged", value: "\(totalLogged)")
                LabeledContent("Non-Transactions Ignored", value: "\(totalIgnored)")
                LabeledContent("Last Result", value: lastOutcome)
                if let lastCheckedAt {
                    LabeledContent("Last Run", value: lastCheckedAt.formatted(date: .abbreviated, time: .shortened))
                }

                Button("Reset Counters", role: .destructive) {
                    AutomationStats.shared.reset()
                    refreshStats()
                }
            }

            Section("Customization & Testing") {
                NavigationLink {
                    MoneyBlocksView()
                } label: {
                    let activeCount = moneyBlocks.filter(\.isActive).count
                    let activeTotal = SpendingQueryService.totalActiveBlockedAmount(in: moneyBlocks)
                    HStack {
                        Label("Money Blocking & Mandates", systemImage: "lock.fill")
                        Spacer()
                        Text(activeCount > 0 ? "\(activeCount) • \(INRFormatter.format(activeTotal))" : "None active")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    AccountsManagerView()
                } label: {
                    HStack {
                        Label("Cards & Accounts", systemImage: "creditcard.fill")
                        Spacer()
                        Text("\(accountAliases.count) named")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    MerchantAliasesManagerView()
                } label: {
                    HStack {
                        Label("Merchant & VPA Aliases", systemImage: "person.text.rectangle.fill")
                        Spacer()
                        Text("\(merchantAliases.count)")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    MessageTesterView()
                } label: {
                    Label("Test Message Decision Funnel", systemImage: "waveform.path.ecg")
                }

                NavigationLink {
                    RulesManagerView()
                } label: {
                    HStack {
                        Label("Message Rules", systemImage: "wand.and.stars")
                        Spacer()
                        Text("\(rules.count)")
                            .foregroundStyle(.secondary)
                    }
                }

                NavigationLink {
                    CategoriesManagerView()
                } label: {
                    HStack {
                        Label("Categories & INR Budgets", systemImage: "folder.fill")
                        Spacer()
                        Text("\(categories.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            refreshStats()
        }
        .sheet(isPresented: $showingExportSheet) {
            ExportDataSheet()
        }
    }

    private func refreshStats() {
        totalChecked = AutomationStats.shared.totalChecked
        totalLogged = AutomationStats.shared.totalLogged
        totalIgnored = AutomationStats.shared.totalIgnored
        lastCheckedAt = AutomationStats.shared.lastCheckedAt
        lastOutcome = AutomationStats.shared.lastOutcome
    }
}
