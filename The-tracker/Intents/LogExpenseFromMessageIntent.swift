import AppIntents
import Foundation
import SwiftData

struct LogExpenseFromMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "Process Message for Expense"
    static let description = IntentDescription(
        "Evaluates an incoming text message locally with Apple Intelligence and logs it in INR if it is a valid transaction."
    )
    static let supportedModes: IntentModes = [.background]

    @Parameter(
        title: "Message Text",
        description: "The incoming SMS or text message content passed from Shortcuts."
    )
    var messageText: String

    @Parameter(
        title: "Sender",
        description: "Optional sender name, phone number, or bank header."
    )
    var sender: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Process \(\.$messageText) from \(\.$sender) for expense")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let context = PersistenceController.shared.container.mainContext
        let report = await MessageIngestionCoordinator.ingest(
            message: messageText,
            sender: sender ?? "",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: true
        )
        return .result(value: report.detail)
    }
}

