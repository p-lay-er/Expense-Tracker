import Foundation
import SwiftData

enum AppGroupDefaults {
    static let appGroupIdentifier = "group.com.laypatel.expense-tracker"
    static let monthlyBudgetKey = "monthlyOverallBudget"
    private static let sqliteMigrationDoneKey = "didMigrateSQLiteToAppGroupV1"

    static var shared: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static func sharedContainerSupportDirectory() -> URL? {
        guard let groupRoot = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) else {
            return nil
        }
        return groupRoot
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
    }

    static func sharedStoreURL() -> URL? {
        sharedContainerSupportDirectory()?
            .appendingPathComponent("ExpenseTrackerLocal.store")
    }

    static func migrateLegacyStandardDefaultsIfNeeded() {
        guard let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier) else { return }
        let standardDefaults = UserDefaults.standard

        if sharedDefaults.object(forKey: monthlyBudgetKey) == nil,
           let legacyBudget = standardDefaults.object(forKey: monthlyBudgetKey) as? Double {
            sharedDefaults.set(legacyBudget, forKey: monthlyBudgetKey)
        }

        let statsKeys = [
            "automation.totalChecked",
            "automation.totalLogged",
            "automation.totalIgnored",
            "automation.lastCheckedAt",
            "automation.lastOutcome"
        ]
        let hasSharedStats = sharedDefaults.object(forKey: "automation.totalChecked") != nil
            || sharedDefaults.object(forKey: "automation.lastCheckedAt") != nil
        if !hasSharedStats {
            for key in statsKeys {
                if let value = standardDefaults.object(forKey: key) {
                    sharedDefaults.set(value, forKey: key)
                }
            }
        }
    }

    /// Migrates the legacy SQLite store (`ExpenseTrackerLocal.store` or `default.store`)
    /// from the app sandbox `Application Support` directory into the App Group container
    /// before `ModelContainer` opens, preserving all existing transactions, rules, categories, and aliases.
    static func migrateLegacySQLiteStoreIfNeeded(
        fileManager: FileManager = .default,
        legacySupportDirectory: URL = .applicationSupportDirectory,
        targetStoreURL: URL? = AppGroupDefaults.sharedStoreURL()
    ) {
        guard let targetStoreURL else { return }
        let targetDirectory = targetStoreURL.deletingLastPathComponent()

        if !fileManager.fileExists(atPath: targetDirectory.path) {
            try? fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        }

        // Never overwrite an existing App Group store.
        if fileManager.fileExists(atPath: targetStoreURL.path) {
            shared.set(true, forKey: sqliteMigrationDoneKey)
            return
        }

        let candidates = [
            legacySupportDirectory.appendingPathComponent("ExpenseTrackerLocal.store"),
            legacySupportDirectory.appendingPathComponent("default.store")
        ]

        guard let sourceStoreURL = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) else {
            shared.set(true, forKey: sqliteMigrationDoneKey)
            return
        }

        let suffixes = ["", "-wal", "-shm"]
        var copiedMainFile = false
        for suffix in suffixes {
            let sourceSidecar = URL(fileURLWithPath: sourceStoreURL.path + suffix)
            let targetSidecar = URL(fileURLWithPath: targetStoreURL.path + suffix)
            guard fileManager.fileExists(atPath: sourceSidecar.path) else { continue }
            if !fileManager.fileExists(atPath: targetSidecar.path) {
                do {
                    try fileManager.copyItem(at: sourceSidecar, to: targetSidecar)
                    if suffix.isEmpty {
                        copiedMainFile = true
                    }
                } catch {
                    // Leave legacy store intact so nothing is lost on transient failure.
                }
            }
        }

        if copiedMainFile {
            shared.set(true, forKey: sqliteMigrationDoneKey)
        }
    }
}

@MainActor
final class PersistenceController {
    static let shared = PersistenceController()

    static let schema = Schema([
        Expense.self,
        ExpenseCategory.self,
        MessageRule.self,
        AccountAlias.self,
        MerchantAlias.self,
        MoneyBlock.self,
        MessageArrivalRecord.self
    ])

    let container: ModelContainer
    private var saveObserver: NSObjectProtocol?

    private init() {
        AppGroupDefaults.migrateLegacyStandardDefaultsIfNeeded()
        AppGroupDefaults.migrateLegacySQLiteStoreIfNeeded()

        let configuration: ModelConfiguration
        if let sharedStoreURL = AppGroupDefaults.sharedStoreURL() {
            configuration = ModelConfiguration(
                "ExpenseTrackerLocal",
                schema: Self.schema,
                url: sharedStoreURL
            )
        } else {
            configuration = ModelConfiguration(
                "ExpenseTrackerLocal",
                schema: Self.schema,
                isStoredInMemoryOnly: false
            )
        }

        do {
            let container = try ModelContainer(for: Self.schema, configurations: [configuration])
            self.container = container
            seedDefaultCategoriesIfNeeded(in: container.mainContext)
            seedDefaultMerchantAliasesIfNeeded(in: container.mainContext)
            WidgetSnapshotStore.refresh(from: container.mainContext, reloadTimelines: false)
            observeContextSaves(for: container)
        } catch {
            fatalError("Failed to initialize local SwiftData container: \(error)")
        }
    }

    static func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "ExpenseTrackerInMemory",
            schema: schema,
            isStoredInMemoryOnly: true
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func observeContextSaves(for container: ModelContainer) {
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                WidgetSnapshotStore.refresh(from: container.mainContext)
            }
        }
    }

    func seedDefaultCategoriesIfNeeded(in context: ModelContext) {
        let descriptor = FetchDescriptor<ExpenseCategory>()
        let existingCount = (try? context.fetchCount(descriptor)) ?? 0
        guard existingCount == 0 else { return }

        for seed in ExpenseCategory.defaultSeeds {
            let category = ExpenseCategory(
                name: seed.name,
                sfSymbol: seed.sfSymbol,
                colorHex: seed.colorHex,
                monthlyBudget: seed.monthlyBudget,
                sortOrder: seed.sortOrder,
                isSystem: true
            )
            context.insert(category)
        }
        try? context.save()
    }

    func seedDefaultMerchantAliasesIfNeeded(in context: ModelContext) {
        let descriptor = FetchDescriptor<MerchantAlias>()
        let existing = (try? context.fetch(descriptor)) ?? []
        let existingPatterns = Set(existing.map { $0.pattern.lowercased() })

        var insertedAny = false
        for seed in MerchantAlias.defaultSeeds where !existingPatterns.contains(seed.pattern.lowercased()) {
            let alias = MerchantAlias(
                pattern: seed.pattern,
                normalizedName: seed.normalizedName,
                defaultCategoryName: seed.defaultCategoryName,
                isSeed: true
            )
            context.insert(alias)
            insertedAny = true
        }
        if insertedAny {
            try? context.save()
        }
    }
}

enum AutomationOutcome: String, Sendable {
    case loggedApproved = "Logged automatically"
    case queuedForApproval = "Queued for approval"
    case moneyBlocked = "Money blocked (Mandate / IPO)"
    case moneyUnblocked = "Blocked money released"
    case moneyBlockDeducted = "Mandate deducted (Allotted)"
    case selfTransferCancelled = "Self-transfer excluded"
    case ignoredNonTransaction = "Ignored (not a transaction)"
    case ignoredByRule = "Ignored by user rule"
    case skippedDuplicate = "Skipped duplicate"
}

@MainActor
final class AutomationStats {
    static let shared = AutomationStats()

    private var defaults: UserDefaults {
        AppGroupDefaults.shared
    }

    private enum Keys {
        static let totalChecked = "automation.totalChecked"
        static let totalLogged = "automation.totalLogged"
        static let totalIgnored = "automation.totalIgnored"
        static let lastCheckedAt = "automation.lastCheckedAt"
        static let lastOutcome = "automation.lastOutcome"
    }

    var totalChecked: Int {
        defaults.integer(forKey: Keys.totalChecked)
    }

    var totalLogged: Int {
        defaults.integer(forKey: Keys.totalLogged)
    }

    var totalIgnored: Int {
        defaults.integer(forKey: Keys.totalIgnored)
    }

    var lastCheckedAt: Date? {
        defaults.object(forKey: Keys.lastCheckedAt) as? Date
    }

    var lastOutcome: String {
        defaults.string(forKey: Keys.lastOutcome) ?? "No messages processed yet"
    }

    func record(outcome: AutomationOutcome) {
        defaults.set(totalChecked + 1, forKey: Keys.totalChecked)
        defaults.set(Date(), forKey: Keys.lastCheckedAt)
        defaults.set(outcome.rawValue, forKey: Keys.lastOutcome)

        switch outcome {
        case .loggedApproved, .queuedForApproval, .moneyBlocked, .moneyUnblocked, .moneyBlockDeducted:
            defaults.set(totalLogged + 1, forKey: Keys.totalLogged)
        case .ignoredNonTransaction, .ignoredByRule, .skippedDuplicate, .selfTransferCancelled:
            defaults.set(totalIgnored + 1, forKey: Keys.totalIgnored)
        }
    }

    func reset() {
        defaults.removeObject(forKey: Keys.totalChecked)
        defaults.removeObject(forKey: Keys.totalLogged)
        defaults.removeObject(forKey: Keys.totalIgnored)
        defaults.removeObject(forKey: Keys.lastCheckedAt)
        defaults.removeObject(forKey: Keys.lastOutcome)
    }
}
