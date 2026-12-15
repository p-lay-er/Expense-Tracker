import AppIntents
import Foundation
import SwiftData

struct AskExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Expense Assistant"
    static let description = IntentDescription(
        "Ask an on-device question about your INR spending, budgets, or credit card milestones."
    )
    static let supportedModes: IntentModes = [.background]

    @Parameter(title: "Question", requestValueDialog: "What would you like to know about your spending?")
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask \(\.$question)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let context = PersistenceController.shared.container.mainContext
        _ = await ShareIntakeService.drainPendingIntakes(in: context)

        let expenses = (try? context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
        let aliases = (try? context.fetch(FetchDescriptor<AccountAlias>())) ?? []
        let categories = (try? context.fetch(FetchDescriptor<ExpenseCategory>())) ?? []

        let answer = await ExpenseInsightsService.answerQuestion(
            question,
            expenses: expenses,
            aliases: aliases,
            categories: categories,
            monthDate: Date()
        )

        return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
    }
}
