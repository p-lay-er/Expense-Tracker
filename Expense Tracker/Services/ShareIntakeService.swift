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
                let draft = await ReceiptOCRService.parseReceiptText(item.text, in: context)
                let cleanMerchant = (item.overrideMerchant?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? item.overrideMerchant!.trimmingCharacters(in: .whitespacesAndNewlines)
                    : draft.merchant
                let categoryName = (item.overrideCategory?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? item.overrideCategory!.trimmingCharacters(in: .whitespacesAndNewlines)
                    : draft.categoryName
                let combinedNotes = [item.notes ?? "", draft.notes]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " • ")

                let expense = Expense(
                    amount: overrideAmount,
                    merchant: cleanMerchant,
                    rawMerchant: draft.rawMerchant,
                    upiVpa: draft.upiVpa,
                    date: item.createdAt,
                    transactionKind: draft.transactionKind,
                    paymentMethod: draft.paymentMethod,
                    accountHint: draft.accountHint,
                    categoryName: categoryName,
                    rawMessage: item.text,
                    sender: item.sender,
                    confidence: .high,
                    confidenceReason: "Confirmed via Share Sheet (\(item.sourceLabel))",
                    approvalStatus: .approved,
                    source: .shareExtension,
                    notes: combinedNotes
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
