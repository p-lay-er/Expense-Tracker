import AppIntents

struct ExpenseAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetCurrentMonthSpendIntent(),
            phrases: [
                "How much have I spent in \(.applicationName)",
                "Check my monthly spend in \(.applicationName)",
                "What is my spend in \(.applicationName)"
            ],
            shortTitle: "Monthly Spend",
            systemImageName: "indianrupeesign.circle.fill"
        )

        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log an expense in \(.applicationName)",
                "Add a spend in \(.applicationName)"
            ],
            shortTitle: "Log Expense",
            systemImageName: "plus.circle.fill"
        )

        AppShortcut(
            intent: AskExpenseIntent(),
            phrases: [
                "Ask \(.applicationName) about my spending",
                "Check my budget in \(.applicationName)"
            ],
            shortTitle: "Ask Assistant",
            systemImageName: "sparkles"
        )

        AppShortcut(
            intent: LogExpenseFromMessageIntent(),
            phrases: [
                "Process bank message in \(.applicationName)"
            ],
            shortTitle: "Process Message",
            systemImageName: "message.badge.filled.fill"
        )
    }
}
