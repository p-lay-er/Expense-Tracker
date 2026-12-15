import SwiftData
import SwiftUI

private enum AppTab: String, CaseIterable, Identifiable {
    case overview
    case transactions
    case insights
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .transactions: return "Transactions"
        case .insights: return "Insights"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "indianrupeesign.circle.fill"
        case .transactions: return "list.bullet.rectangle.portrait.fill"
        case .insights: return "chart.pie.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppGroupDefaults.monthlyBudgetKey, store: AppGroupDefaults.shared)
    private var monthlyOverallBudget: Double = 40000

    @Query(
        filter: #Predicate<Expense> { $0.approvalStatusRaw == "pendingApproval" }
    ) private var pendingExpenses: [Expense]

    @State private var selectedTab: AppTab = .overview
    @State private var showingDeepLinkedAddExpense = false
    @State private var deepLinkedEntryMode: AddExpenseSheet.EntryMode = .scanReceipt

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(AppTab.overview.title, systemImage: AppTab.overview.systemImage, value: .overview) {
                NavigationStack {
                    OverviewView()
                }
            }

            Tab(AppTab.transactions.title, systemImage: AppTab.transactions.systemImage, value: .transactions) {
                NavigationStack {
                    TransactionsView()
                }
            }
            .badge(pendingExpenses.count)

            Tab(AppTab.insights.title, systemImage: AppTab.insights.systemImage, value: .insights) {
                NavigationStack {
                    InsightsView()
                }
            }

            Tab(AppTab.settings.title, systemImage: AppTab.settings.systemImage, value: .settings) {
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .onAppear {
            syncBackgroundIntakesAndWidgets()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                syncBackgroundIntakesAndWidgets()
            }
        }
        .onChange(of: monthlyOverallBudget) { _, _ in
            WidgetSnapshotStore.refresh(from: modelContext)
        }
        .onOpenURL { url in
            handleDeepLink(url)
        }
        .sheet(isPresented: $showingDeepLinkedAddExpense) {
            AddExpenseSheet(initialMode: deepLinkedEntryMode)
        }
    }

    private func syncBackgroundIntakesAndWidgets() {
        Task {
            _ = await ShareIntakeService.drainPendingIntakes(in: modelContext)
            WidgetSnapshotStore.refresh(from: modelContext)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "laysexpensetracker" else { return }
        let host = (url.host ?? "").lowercased()

        switch host {
        case "scan-receipt":
            selectedTab = .overview
            deepLinkedEntryMode = .scanReceipt
            showingDeepLinkedAddExpense = true
        case "import-share":
            Task {
                let imported = await ShareIntakeService.drainPendingIntakes(in: modelContext)
                WidgetSnapshotStore.refresh(from: modelContext)
                selectedTab = imported > 0 ? .transactions : .overview
            }
        default:
            break
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(PersistenceController.shared.container)
}
