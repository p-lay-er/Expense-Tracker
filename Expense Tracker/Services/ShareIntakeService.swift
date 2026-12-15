import Foundation
import SwiftData

nonisolated struct PendingShareIntake: Codable, Sendable, Identifiable {
    let id: UUID
    let text: String
    let sender: String
    let sourceLabel: String
    let createdAt: Date
    let overrideAmount: Double?
    let overrideMerchant: String?
    let overrideCategory: String?
    let notes: String?
}

enum ShareIntakeQueue {
    static let directoryName = "pending-share-intakes"

    static func queueDirectoryURL() -> URL? {
        guard let groupRoot = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroupDefaults.appGroupIdentifier
        ) else {
            return nil
        }
        let dir = groupRoot.appendingPathComponent(directoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func enqueue(_ intake: PendingShareIntake) -> Bool {
        guard let dir = queueDirectoryURL() else { return false }
        let fileURL = dir.appendingPathComponent("\(intake.id.uuidString).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(intake) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    static func loadAll() -> [(url: URL, item: PendingShareIntake)] {
        guard let dir = queueDirectoryURL() else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        return files
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let item = try? decoder.decode(PendingShareIntake.self, from: data) else {
                    return nil
                }
                return (url, item)
            }
            .sorted { $0.item.createdAt < $1.item.createdAt }
    }

    static func remove(url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor
enum ShareIntakeService {
    @discardableResult
    static func drainPendingIntakes(in context: ModelContext) async -> Int {
        let pending = ShareIntakeQueue.loadAll()
        guard !pending.isEmpty else { return 0 }

        var processedCount = 0
        for (fileURL, item) in pending {
            if let overrideAmount = item.overrideAmount, overrideAmount > 0 {
                let catDescriptor = FetchDescriptor<ExpenseCategory>(sortBy: [SortDescriptor(\.sortOrder)])
                let categories = (try? context.fetch(catDescriptor)) ?? []
                let categoryNames = categories.isEmpty ? ExpenseCategory.defaultSeeds.map(\.name) : categories.map(\.name)

                let aliasDescriptor = FetchDescriptor<MerchantAlias>()
                let aliasModels = (try? context.fetch(aliasDescriptor)) ?? []
                let aliasSnapshots = aliasModels.map {
                    MerchantAliasSnapshot(
                        id: $0.id,
                        pattern: $0.pattern,
                        normalizedName: $0.normalizedName,
                        defaultCategoryName: $0.defaultCategoryName,
                        isSeed: $0.isSeed
                    )
                }

                let parsed = await ExpenseParserService.parseMessage(
                    item.text,
                    sender: item.sender,
                    availableCategories: categoryNames,
                    merchantAliases: aliasSnapshots
                )
                let cleanMerchant: String
                if let overrideMerchant = item.overrideMerchant?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !overrideMerchant.isEmpty {
                    cleanMerchant = overrideMerchant
                } else if !parsed.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cleanMerchant = parsed.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    cleanMerchant = "Shared Expense"
                }

                let categoryName = (item.overrideCategory?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? item.overrideCategory!.trimmingCharacters(in: .whitespacesAndNewlines)
                    : parsed.categoryName
                let cleanNotes = item.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let upiVpa = parsed.upiVpa.isEmpty ? MerchantAliasResolver.extractUpiVpa(from: item.text) : parsed.upiVpa
                let accountHint = parsed.accountHint.isEmpty
                    ? ExpenseParserService.extractAccountHint(from: item.text)
                    : parsed.accountHint

                let expense = Expense(
                    amount: overrideAmount,
                    merchant: cleanMerchant,
                    rawMerchant: parsed.rawMerchant,
                    upiVpa: upiVpa,
                    date: item.createdAt,
                    transactionKind: parsed.transactionKind,
                    paymentMethod: parsed.paymentMethod,
                    accountHint: AccountKeyNormalizer.normalize(accountHint),
                    categoryName: categoryName,
                    rawMessage: item.text,
                    sender: item.sender,
                    confidence: .high,
                    confidenceReason: "Confirmed via Share Sheet (\(item.sourceLabel))",
                    approvalStatus: .approved,
                    source: .shareExtension,
                    notes: cleanNotes
                )
                MessageIngestionCoordinator.reconcileLinks(for: expense, in: context)
                context.insert(expense)
                try? context.save()
                processedCount += 1
            } else {
                let report = await MessageIngestionCoordinator.ingest(
                    message: item.text,
                    sender: item.sender,
                    source: .shareExtension,
                    date: item.createdAt,
                    in: context,
                    recordStats: true
                )
                if report.expenseID != nil {
                    processedCount += 1
                }
            }
            ShareIntakeQueue.remove(url: fileURL)
        }

        if processedCount > 0 {
            WidgetSnapshotStore.refresh(from: context)
        }
        return processedCount
    }
}
