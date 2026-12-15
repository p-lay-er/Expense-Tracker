import Foundation

nonisolated struct ExpenseSnapshotRecord: Sendable, Identifiable {
    let id: UUID
    let amountDecimal: Decimal
    let merchant: String
    let rawMerchant: String
    let upiVpa: String
    let linkedTransactionID: UUID?
    let date: Date
    let transactionKind: TransactionKind
    let paymentMethod: PaymentMethod
    let accountHint: String
    let categoryName: String
    let notes: String
    let isPendingApproval: Bool
    let source: ExpenseSource

    var amountDouble: Double {
        NSDecimalNumber(decimal: amountDecimal).doubleValue
    }
}

nonisolated struct CategorySnapshotRecord: Sendable {
    let name: String
    let sfSymbol: String
    let colorHex: String
    let monthlyBudgetDecimal: Decimal
    let sortOrder: Int
}

nonisolated struct AccountAliasSnapshot: Sendable {
    let id: UUID
    let accountKey: String
    let displayName: String
    let bankOrIssuer: String
    let kind: AccountKind
    let billingCycleStartDay: Int
    let milestoneTargetDecimal: Decimal
    let milestonePeriod: MilestonePeriod
}

nonisolated struct MonthlySpendSummary: Sendable {
    struct CategoryNetSpend: Sendable, Identifiable {
        var id: String { name }
        let name: String
        let grossDecimal: Decimal
        let refundDecimal: Decimal
        let netDecimal: Decimal
        let transactionCount: Int
        let sfSymbol: String
        let colorHex: String
        let monthlyBudgetDecimal: Decimal

        var netDouble: Double {
            NSDecimalNumber(decimal: netDecimal).doubleValue
        }

        var grossDouble: Double {
            NSDecimalNumber(decimal: grossDecimal).doubleValue
        }

        var refundDouble: Double {
            NSDecimalNumber(decimal: refundDecimal).doubleValue
        }
    }

    let grossSpentDecimal: Decimal
    let refundsNettedDecimal: Decimal
    let netSpentDecimal: Decimal
    let internalTransfersDecimal: Decimal
    let expenseCount: Int
    let refundCount: Int
    let transferCount: Int
    let pendingCount: Int
    let categories: [CategoryNetSpend]

    var netSpentDouble: Double {
        NSDecimalNumber(decimal: netSpentDecimal).doubleValue
    }

    var grossSpentDouble: Double {
        NSDecimalNumber(decimal: grossSpentDecimal).doubleValue
    }

    var refundsNettedDouble: Double {
        NSDecimalNumber(decimal: refundsNettedDecimal).doubleValue
    }
}

nonisolated struct BillingCycleWindow: Sendable {
    let start: Date
    let endExclusive: Date
    let label: String
}

nonisolated struct MilestoneWindow: Sendable {
    let start: Date
    let endExclusive: Date
    let label: String
}

struct AccountSpendingSummary: Identifiable {
    let id: String
    let normalizedKey: String
    let alias: AccountAlias?
    let displayName: String
    let secondaryLabel: String
    let kind: AccountKind
    let totalSpent: Double
    let grossSpent: Double
    let refundsNetted: Double
    let transactionCount: Int
    let topMerchant: String?
    let expenses: [Expense]
    let blockedAmount: Double
    let activeBlockCount: Int
    let moneyBlocks: [MoneyBlock]
    let billingCycleSpent: Double?
    let billingCycleLabel: String?
    let milestoneTarget: Double
    let milestoneSpent: Double
    let milestoneRemaining: Double
    let milestoneProgress: Double
    let milestonePeriod: MilestonePeriod
    let milestoneLabel: String?

    var isUnassigned: Bool {
        normalizedKey == AccountKeyNormalizer.unassignedKey
    }

    var hasMilestone: Bool {
        milestoneTarget > 0
    }

    var hasBlockedFunds: Bool {
        blockedAmount > 0
    }
}

@MainActor
enum SpendingQueryService {
    static func decimal(from value: Double) -> Decimal {
        let rounded = (value * 100).rounded() / 100
        return Decimal(string: String(format: "%.2f", rounded)) ?? Decimal(value)
    }

    static func snapshots(from expenses: [Expense]) -> [ExpenseSnapshotRecord] {
        expenses.map { expense in
            ExpenseSnapshotRecord(
                id: expense.id,
                amountDecimal: decimal(from: expense.amount),
                merchant: expense.merchant,
                rawMerchant: expense.rawMerchant,
                upiVpa: expense.upiVpa,
                linkedTransactionID: expense.linkedTransactionID,
                date: expense.date,
                transactionKind: expense.transactionKind,
                paymentMethod: expense.paymentMethod,
                accountHint: expense.accountHint,
                categoryName: expense.categoryName,
                notes: expense.notes,
                isPendingApproval: expense.isPendingApproval,
                source: expense.source
            )
        }
    }

    static func categorySnapshots(from categories: [ExpenseCategory]) -> [CategorySnapshotRecord] {
        categories.map { category in
            CategorySnapshotRecord(
                name: category.name,
                sfSymbol: category.sfSymbol,
                colorHex: category.colorHex,
                monthlyBudgetDecimal: decimal(from: category.monthlyBudget),
                sortOrder: category.sortOrder
            )
        }
    }

    static func aliasSnapshots(from aliases: [AccountAlias]) -> [AccountAliasSnapshot] {
        aliases.map { alias in
            AccountAliasSnapshot(
                id: alias.id,
                accountKey: alias.accountKey,
                displayName: alias.displayName,
                bankOrIssuer: alias.bankOrIssuer,
                kind: alias.kind,
                billingCycleStartDay: alias.billingCycleStartDay,
                milestoneTargetDecimal: decimal(from: alias.milestoneTargetAmount),
                milestonePeriod: alias.milestonePeriod
            )
        }
    }

    static func monthlySpendSummary(
        expenses: [Expense],
        categories: [ExpenseCategory] = [],
        monthDate: Date,
        includePending: Bool = false
    ) -> MonthlySpendSummary {
        SpendingMath.monthlySpendSummary(
            expenses: snapshots(from: expenses),
            categories: categorySnapshots(from: categories),
            monthDate: monthDate,
            includePending: includePending
        )
    }

    static func summarizeAccounts(
        expenses: [Expense],
        aliases: [AccountAlias],
        moneyBlocks: [MoneyBlock] = [],
        monthDate: Date? = nil,
        referenceDate: Date = Date()
    ) -> [AccountSpendingSummary] {
        let calendar = Calendar.current
        let aliasLookup = AccountKeyNormalizer.aliasDictionary(from: aliases)

        // Include approved expenses & refunds (exclude pending, income, and internalTransfer)
        let approvedNonTransfer = expenses.filter { expense in
            guard !expense.isPendingApproval else { return false }
            return expense.transactionKind == .expense || expense.transactionKind == .refund
        }

        let periodFiltered = approvedNonTransfer.filter { expense in
            if let monthDate {
                return calendar.isDate(expense.date, equalTo: monthDate, toGranularity: .month)
            }
            return true
        }

        var grouped: [String: [Expense]] = [:]
        for expense in periodFiltered {
            let key = AccountKeyNormalizer.normalize(expense.accountHint)
            let bucketKey = key.isEmpty ? AccountKeyNormalizer.unassignedKey : key.uppercased()
            grouped[bucketKey, default: []].append(expense)
        }

        // Group MoneyBlocks by account key. Active blocks are always surfaced regardless of month filter.
        var groupedBlocks: [String: [MoneyBlock]] = [:]
        for block in moneyBlocks {
            let includeBlock: Bool
            if let monthDate {
                includeBlock = block.isActive
                    || calendar.isDate(block.blockedAt, equalTo: monthDate, toGranularity: .month)
                    || (block.resolvedAt.map { calendar.isDate($0, equalTo: monthDate, toGranularity: .month) } ?? false)
            } else {
                includeBlock = true
            }
            guard includeBlock else { continue }

            let key = AccountKeyNormalizer.normalize(block.accountHint)
            let bucketKey = key.isEmpty ? AccountKeyNormalizer.unassignedKey : key.uppercased()
            groupedBlocks[bucketKey, default: []].append(block)
            if block.isActive && grouped[bucketKey] == nil {
                grouped[bucketKey] = []
            }
        }

        // Also surface configured AccountAliases (e.g. cards with milestones) even if current month has ₹0 spend.
        for alias in aliases {
            let key = AccountKeyNormalizer.normalize(alias.accountKey).uppercased()
            if !key.isEmpty, grouped[key] == nil, monthDate != nil {
                let hasAnyHistory = approvedNonTransfer.contains {
                    AccountKeyNormalizer.matches($0.accountHint, alias.accountKey)
                }
                if hasAnyHistory || alias.milestoneTargetAmount > 0 || alias.billingCycleStartDay != 1 {
                    grouped[key] = []
                }
            }
        }

        return grouped
            .map { bucketKey, items in
                let sortedItems = items.sorted { $0.date > $1.date }
                let accountBlocks = (groupedBlocks[bucketKey] ?? []).sorted { $0.blockedAt > $1.blockedAt }
                let activeBlocks = accountBlocks.filter(\.isActive)
                let blockedDec = activeBlocks.reduce(Decimal.zero) { $0 + decimal(from: $1.amount) }
                let blockedDouble = NSDecimalNumber(decimal: blockedDec).doubleValue

                var grossDec: Decimal = 0
                var refundDec: Decimal = 0
                var merchantTotals: [String: Decimal] = [:]

                for item in sortedItems {
                    let amt = decimal(from: item.amount)
                    if item.transactionKind == .expense {
                        grossDec += amt
                        merchantTotals[item.merchant, default: 0] += amt
                    } else if item.transactionKind == .refund {
                        refundDec += amt
                    }
                }
                let netDec = max(Decimal.zero, grossDec - refundDec)

                let isUnassigned = bucketKey == AccountKeyNormalizer.unassignedKey
                let sampleKey: String
                if isUnassigned {
                    sampleKey = bucketKey
                } else {
                    let rawHint = sortedItems.first?.accountHint ?? accountBlocks.first?.accountHint ?? bucketKey
                    sampleKey = AccountKeyNormalizer.normalize(rawHint)
                }
                let alias = isUnassigned ? nil : AccountKeyNormalizer.alias(for: sampleKey, in: aliasLookup)

                let inferredKind: AccountKind
                if let alias {
                    inferredKind = alias.kind
                } else if isUnassigned {
                    inferredKind = .other
                } else if sortedItems.isEmpty && !accountBlocks.isEmpty {
                    inferredKind = sampleKey.contains("@") ? .upi : .bankAccount
                } else {
                    inferredKind = AccountKeyNormalizer.inferredKind(for: sampleKey, expenses: sortedItems)
                }
                let inferredIssuer = AccountKeyNormalizer.inferredBankOrIssuer(from: sortedItems)

                let displayName: String
                if isUnassigned {
                    displayName = "Unspecified Account"
                } else if let alias, !alias.displayName.isEmpty {
                    displayName = alias.displayName
                } else if !inferredIssuer.isEmpty {
                    displayName = "\(inferredIssuer) \(sampleKey)"
                } else {
                    displayName = sampleKey
                }

                let secondaryLabel: String
                if isUnassigned {
                    secondaryLabel = "Cash or alerts without a card/account number"
                } else if let alias, !alias.displayName.isEmpty {
                    if !alias.bankOrIssuer.isEmpty {
                        secondaryLabel = "\(alias.bankOrIssuer) • \(sampleKey)"
                    } else {
                        secondaryLabel = "\(alias.kind.displayName) • \(sampleKey)"
                    }
                } else {
                    secondaryLabel = "Tap to name this \(inferredKind.displayName.lowercased())"
                }

                let topMerchant = merchantTotals.max(by: { $0.value < $1.value })?.key

                // Billing cycle & milestone calculations across all approved transactions for this account
                var cycleSpentDouble: Double?
                var cycleLabel: String?
                var milestoneTarget = 0.0
                var milestoneSpent = 0.0
                var milestoneRemaining = 0.0
                var milestoneProgress = 0.0
                var milestonePeriod: MilestonePeriod = .monthly
                var milestoneLabel: String?

                if !isUnassigned, let alias {
                    let allAccountExpenses = approvedNonTransfer.filter {
                        AccountKeyNormalizer.matches($0.accountHint, alias.accountKey)
                    }
                    let effectiveRef = monthDate ?? referenceDate
                    if alias.kind == .creditCard || alias.billingCycleStartDay > 1 {
                        let cycleWindow = SpendingMath.billingCycleWindow(
                            startDay: alias.billingCycleStartDay,
                            containing: effectiveRef,
                            calendar: calendar
                        )
                        let cycleSpendDec = SpendingMath.netSpend(
                            in: snapshots(from: allAccountExpenses),
                            from: cycleWindow.start,
                            toExclusive: cycleWindow.endExclusive
                        )
                        cycleSpentDouble = NSDecimalNumber(decimal: cycleSpendDec).doubleValue
                        cycleLabel = cycleWindow.label
                    }

                    if alias.milestoneTargetAmount > 0 {
                        milestoneTarget = alias.milestoneTargetAmount
                        milestonePeriod = alias.milestonePeriod
                        let window = SpendingMath.milestoneWindow(
                            period: alias.milestonePeriod,
                            billingCycleStartDay: alias.billingCycleStartDay,
                            containing: effectiveRef,
                            calendar: calendar
                        )
                        let mSpentDec = SpendingMath.netSpend(
                            in: snapshots(from: allAccountExpenses),
                            from: window.start,
                            toExclusive: window.endExclusive
                        )
                        let mTargetDec = decimal(from: alias.milestoneTargetAmount)
                        let mRemainingDec = max(Decimal.zero, mTargetDec - mSpentDec)
                        milestoneSpent = NSDecimalNumber(decimal: mSpentDec).doubleValue
                        milestoneRemaining = NSDecimalNumber(decimal: mRemainingDec).doubleValue
                        milestoneProgress = milestoneTarget > 0 ? min(1.0, milestoneSpent / milestoneTarget) : 0
                        milestoneLabel = window.label
                    }
                }

                return AccountSpendingSummary(
                    id: bucketKey,
                    normalizedKey: isUnassigned ? AccountKeyNormalizer.unassignedKey : sampleKey,
                    alias: alias,
                    displayName: displayName,
                    secondaryLabel: secondaryLabel,
                    kind: inferredKind,
                    totalSpent: NSDecimalNumber(decimal: netDec).doubleValue,
                    grossSpent: NSDecimalNumber(decimal: grossDec).doubleValue,
                    refundsNetted: NSDecimalNumber(decimal: refundDec).doubleValue,
                    transactionCount: sortedItems.filter { $0.transactionKind == .expense }.count,
                    topMerchant: topMerchant,
                    expenses: sortedItems,
                    blockedAmount: blockedDouble,
                    activeBlockCount: activeBlocks.count,
                    moneyBlocks: accountBlocks,
                    billingCycleSpent: cycleSpentDouble,
                    billingCycleLabel: cycleLabel,
                    milestoneTarget: milestoneTarget,
                    milestoneSpent: milestoneSpent,
                    milestoneRemaining: milestoneRemaining,
                    milestoneProgress: milestoneProgress,
                    milestonePeriod: milestonePeriod,
                    milestoneLabel: milestoneLabel
                )
            }
            .sorted { lhs, rhs in
                if lhs.isUnassigned != rhs.isUnassigned {
                    return !lhs.isUnassigned
                }
                if (lhs.totalSpent + lhs.blockedAmount) != (rhs.totalSpent + rhs.blockedAmount) {
                    return (lhs.totalSpent + lhs.blockedAmount) > (rhs.totalSpent + rhs.blockedAmount)
                }
                return lhs.totalSpent > rhs.totalSpent
            }
    }

    static func totalActiveBlockedAmount(in blocks: [MoneyBlock]) -> Double {
        let dec = blocks
            .filter(\.isActive)
            .reduce(Decimal.zero) { $0 + decimal(from: $1.amount) }
        return NSDecimalNumber(decimal: dec).doubleValue
    }
}

nonisolated enum SpendingMath {
    static func decimal(from value: Double) -> Decimal {
        let rounded = (value * 100).rounded() / 100
        return Decimal(string: String(format: "%.2f", rounded)) ?? Decimal(value)
    }

    static func netSpend(
        in records: [ExpenseSnapshotRecord],
        from startDate: Date,
        toExclusive endDate: Date
    ) -> Decimal {
        var gross: Decimal = 0
        var refunds: Decimal = 0
        for record in records where !record.isPendingApproval && record.date >= startDate && record.date < endDate {
            switch record.transactionKind {
            case .expense:
                gross += record.amountDecimal
            case .refund:
                refunds += record.amountDecimal
            case .income, .internalTransfer:
                break
            }
        }
        return max(Decimal.zero, gross - refunds)
    }

    static func monthlySpendSummary(
        expenses: [ExpenseSnapshotRecord],
        categories: [CategorySnapshotRecord],
        monthDate: Date,
        includePending: Bool = false,
        calendar: Calendar = .current
    ) -> MonthlySpendSummary {
        let categoryLookup = Dictionary(
            categories.map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let monthRecords = expenses.filter { record in
            calendar.isDate(record.date, equalTo: monthDate, toGranularity: .month)
        }
        let pendingCount = monthRecords.filter(\.isPendingApproval).count
        let approvedMonth = monthRecords.filter { record in
            includePending || !record.isPendingApproval
        }

        var grossTotal: Decimal = 0
        var refundTotal: Decimal = 0
        var transferTotal: Decimal = 0
        var expenseCount = 0
        var refundCount = 0
        var transferCount = 0

        var grossByCat: [String: Decimal] = [:]
        var refundByCat: [String: Decimal] = [:]
        var countByCat: [String: Int] = [:]

        for item in approvedMonth {
            switch item.transactionKind {
            case .expense:
                grossTotal += item.amountDecimal
                expenseCount += 1
                grossByCat[item.categoryName, default: 0] += item.amountDecimal
                countByCat[item.categoryName, default: 0] += 1
            case .refund:
                refundTotal += item.amountDecimal
                refundCount += 1
                refundByCat[item.categoryName, default: 0] += item.amountDecimal
            case .internalTransfer:
                transferTotal += item.amountDecimal
                transferCount += 1
            case .income:
                break
            }
        }

        let allCategoryNames = Set(grossByCat.keys).union(refundByCat.keys)
        let categorySummaries: [MonthlySpendSummary.CategoryNetSpend] = allCategoryNames
            .compactMap { name in
                let gross = grossByCat[name] ?? 0
                let refund = refundByCat[name] ?? 0
                let net = max(Decimal.zero, gross - refund)
                let count = countByCat[name] ?? 0
                guard gross > 0 || net > 0 else { return nil }
                let meta = categoryLookup[name]
                return MonthlySpendSummary.CategoryNetSpend(
                    name: name,
                    grossDecimal: gross,
                    refundDecimal: refund,
                    netDecimal: net,
                    transactionCount: count,
                    sfSymbol: meta?.sfSymbol ?? "folder.fill",
                    colorHex: meta?.colorHex ?? "#64748B",
                    monthlyBudgetDecimal: meta?.monthlyBudgetDecimal ?? 0
                )
            }
            .sorted { lhs, rhs in
                if lhs.netDecimal != rhs.netDecimal {
                    return lhs.netDecimal > rhs.netDecimal
                }
                return lhs.name < rhs.name
            }

        let netTotal = max(Decimal.zero, grossTotal - refundTotal)

        return MonthlySpendSummary(
            grossSpentDecimal: grossTotal,
            refundsNettedDecimal: refundTotal,
            netSpentDecimal: netTotal,
            internalTransfersDecimal: transferTotal,
            expenseCount: expenseCount,
            refundCount: refundCount,
            transferCount: transferCount,
            pendingCount: pendingCount,
            categories: categorySummaries
        )
    }

    static func billingCycleWindow(
        startDay: Int,
        containing referenceDate: Date,
        calendar: Calendar = .current
    ) -> BillingCycleWindow {
        let clampedStart = min(max(startDay, 1), 31)
        let refDay = calendar.component(.day, from: referenceDate)
        let refMonthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: referenceDate)) ?? referenceDate

        let cycleMonthStart: Date
        if refDay >= clampedStart {
            cycleMonthStart = refMonthStart
        } else {
            cycleMonthStart = calendar.date(byAdding: .month, value: -1, to: refMonthStart) ?? refMonthStart
        }

        let cycleStart = clampedDate(inMonthStart: cycleMonthStart, day: clampedStart, calendar: calendar)
        let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: cycleMonthStart) ?? cycleMonthStart
        let cycleEndExclusive = clampedDate(inMonthStart: nextMonthStart, day: clampedStart, calendar: calendar)
        let inclusiveEnd = calendar.date(byAdding: .day, value: -1, to: cycleEndExclusive) ?? cycleEndExclusive

        let label = "\(cycleStart.formatted(.dateTime.day().month(.abbreviated))) – \(inclusiveEnd.formatted(.dateTime.day().month(.abbreviated)))"
        return BillingCycleWindow(start: cycleStart, endExclusive: cycleEndExclusive, label: label)
    }

    static func milestoneWindow(
        period: MilestonePeriod,
        billingCycleStartDay: Int,
        containing referenceDate: Date,
        calendar: Calendar = .current
    ) -> MilestoneWindow {
        switch period {
        case .monthly:
            let cycle = billingCycleWindow(startDay: billingCycleStartDay, containing: referenceDate, calendar: calendar)
            return MilestoneWindow(start: cycle.start, endExclusive: cycle.endExclusive, label: cycle.label)
        case .quarterly:
            let year = calendar.component(.year, from: referenceDate)
            let month = calendar.component(.month, from: referenceDate)
            let quarterIndex = (month - 1) / 3
            let quarterStartMonth = quarterIndex * 3 + 1
            let start = calendar.date(from: DateComponents(year: year, month: quarterStartMonth, day: 1)) ?? referenceDate
            let endExclusive = calendar.date(byAdding: .month, value: 3, to: start) ?? referenceDate
            return MilestoneWindow(
                start: start,
                endExclusive: endExclusive,
                label: "Q\(quarterIndex + 1) \(year)"
            )
        case .annual:
            let year = calendar.component(.year, from: referenceDate)
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? referenceDate
            let endExclusive = calendar.date(byAdding: .year, value: 1, to: start) ?? referenceDate
            return MilestoneWindow(
                start: start,
                endExclusive: endExclusive,
                label: "FY/CY \(year)"
            )
        }
    }

    private static func clampedDate(inMonthStart monthStart: Date, day: Int, calendar: Calendar) -> Date {
        let range = calendar.range(of: .day, in: .month, for: monthStart)
        let maxDay = range?.upperBound.advanced(by: -1) ?? 28
        let targetDay = min(day, maxDay)
        var comps = calendar.dateComponents([.year, .month], from: monthStart)
        comps.day = targetDay
        return calendar.date(from: comps) ?? monthStart
    }
}
