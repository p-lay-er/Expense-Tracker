import AppIntents
import Foundation
import SwiftData

enum IntentPaymentMethodOption: String, AppEnum {
    case upi
    case creditCard
    case debitCard
    case cash
    case bankTransfer
    case wallet

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Payment Method")
    static let caseDisplayRepresentations: [IntentPaymentMethodOption: DisplayRepresentation] = [
        .upi: "UPI",
        .creditCard: "Credit Card",
        .debitCard: "Debit Card",
        .cash: "Cash",
        .bankTransfer: "Bank Transfer",
        .wallet: "Wallet"
    ]

    var domainValue: PaymentMethod {
        switch self {
        case .upi: return .upi
        case .creditCard: return .creditCard
        case .debitCard: return .debitCard
        case .cash: return .cash
        case .bankTransfer: return .bankTransfer
        case .wallet: return .wallet
        }
    }
}

struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log INR Expense"
    static let description = IntentDescription(
        "Quickly log an INR expense using Siri or Shortcuts."
    )
    static let supportedModes: IntentModes = [.background]

    @Parameter(title: "Amount (INR)", requestValueDialog: "How much did you spend in Rupees?")
    var amount: Double

    @Parameter(title: "Merchant", requestValueDialog: "Where did you spend it?")
    var merchant: String

    @Parameter(title: "Category")
    var categoryName: String?

    @Parameter(title: "Payment Method", default: .upi)
    var paymentMethod: IntentPaymentMethodOption

    @Parameter(title: "Notes")
    var notes: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log ₹\(\.$amount) at \(\.$merchant)") {
            \.$categoryName
            \.$paymentMethod
            \.$notes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard amount > 0 else {
            return .result(
                value: "Invalid amount",
                dialog: "Please provide an INR amount greater than zero."
            )
        }

        let context = PersistenceController.shared.container.mainContext
        _ = await ShareIntakeService.drainPendingIntakes(in: context)

        let categories = (try? context.fetch(FetchDescriptor<ExpenseCategory>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let categoryNames = categories.isEmpty ? ExpenseCategory.defaultSeeds.map(\.name) : categories.map(\.name)

        let aliasModels = (try? context.fetch(FetchDescriptor<MerchantAlias>())) ?? []
        let aliasSnapshots = aliasModels.map {
            MerchantAliasSnapshot(
                id: $0.id,
                pattern: $0.pattern,
                normalizedName: $0.normalizedName,
                defaultCategoryName: $0.defaultCategoryName,
                isSeed: $0.isSeed
            )
        }

        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolution = MerchantAliasResolver.resolve(
            rawMerchant: trimmedMerchant,
            upiVpa: "",
            message: trimmedMerchant,
            aliases: aliasSnapshots
        )

        let chosenCategory: String
        if let explicitCat = categoryName?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitCat.isEmpty {
            chosenCategory = ExpenseParserService.resolveCategoryName(explicitCat, availableCategories: categoryNames)
        } else if let aliasCat = resolution.categoryName {
            chosenCategory = ExpenseParserService.resolveCategoryName(aliasCat, availableCategories: categoryNames)
        } else {
            chosenCategory = ExpenseParserService.fallbackParse(
                message: "Rs \(amount) paid to \(resolution.merchant)",
                sender: "",
                availableCategories: categoryNames,
                merchantAliases: aliasSnapshots,
                fallbackNote: ""
            ).categoryName
        }

        let expense = Expense(
            amount: amount,
            merchant: resolution.merchant,
            rawMerchant: resolution.rawMerchant,
            date: Date(),
            transactionKind: .expense,
            paymentMethod: paymentMethod.domainValue,
            categoryName: chosenCategory,
            confidence: .high,
            confidenceReason: "Logged via Siri / App Intent",
            approvalStatus: .approved,
            source: .manual,
            notes: notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        )

        MessageIngestionCoordinator.reconcileLinks(for: expense, in: context)
        context.insert(expense)
        try? context.save()
        WidgetSnapshotStore.refresh(from: context)

        let formatted = INRFormatter.format(amount)
        let message = "Logged \(formatted) at \(expense.merchant) under \(expense.categoryName)."
        return .result(value: message, dialog: IntentDialog(stringLiteral: message))
    }
}
