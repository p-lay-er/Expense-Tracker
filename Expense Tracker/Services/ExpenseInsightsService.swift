import Foundation
import FoundationModels

nonisolated struct FetchTransactionsTool: Tool, Sendable {
    let name = "fetch_transactions"
    let description = "Fetch matching local INR transactions by merchant, category, transaction type, or recency."

    let records: [ExpenseSnapshotRecord]
    let referenceDate: Date

    @Generable
    struct Arguments {
        @Guide(description: "Optional merchant, UPI VPA, or note substring filter, or empty string.")
        var merchantQuery: String

        @Guide(description: "Optional category name filter, or empty string.")
        var categoryName: String

        @Guide(description: "Days back from referenceDate to search (e.g., 7, 30, 90), or 0 for selected month.")
        var daysBack: Int

        @Guide(description: "Filter type: all, expense, refund, or internalTransfer.")
        var transactionType: String

        @Guide(description: "Max rows to return (1 to 25).", .range(1...25))
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let calendar = Calendar.current
        let merchantNeedle = arguments.merchantQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let categoryNeedle = arguments.categoryName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kindFilter = arguments.transactionType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = records.filter { item in
            guard !item.isPendingApproval else { return false }

            if arguments.daysBack > 0 {
                let cutoff = calendar.date(byAdding: .day, value: -arguments.daysBack, to: referenceDate) ?? referenceDate
                guard item.date >= cutoff else { return false }
            } else {
                guard calendar.isDate(item.date, equalTo: referenceDate, toGranularity: .month) else {
                    return false
                }
            }

            if !merchantNeedle.isEmpty {
                let hay = "\(item.merchant) \(item.rawMerchant) \(item.upiVpa) \(item.notes)".lowercased()
                guard hay.contains(merchantNeedle) else { return false }
            }

            if !categoryNeedle.isEmpty {
                guard item.categoryName.lowercased().contains(categoryNeedle) else { return false }
            }

            switch kindFilter {
            case "expense":
                guard item.transactionKind == .expense else { return false }
            case "refund":
                guard item.transactionKind == .refund else { return false }
            case "internaltransfer", "transfer":
                guard item.transactionKind == .internalTransfer else { return false }
            default:
                break
            }

            return true
        }
        .sorted { $0.date > $1.date }

        let sliced = Array(filtered.prefix(max(1, min(arguments.limit, 25))))
        var netSubtotal: Decimal = 0
        for item in filtered {
            switch item.transactionKind {
            case .expense: netSubtotal += item.amountDecimal
            case .refund: netSubtotal -= item.amountDecimal
            case .income, .internalTransfer: break
            }
        }

        if sliced.isEmpty {
            return "No matching transactions found."
        }

        let lines = sliced.map { item in
            let dateStr = item.date.formatted(.dateTime.day().month(.abbreviated).year())
            let acct = item.accountHint.isEmpty ? "" : " [\(item.accountHint)]"
            return "- \(dateStr): \(item.merchant) • \(item.categoryName) • \(item.transactionKind.displayName) • \(INRFormatter.formatDecimal(item.amountDecimal))\(acct)"
        }.joined(separator: "\n")

        return """
        Matched \(filtered.count) transaction(s). Exact net subtotal (expenses minus refunds, excluding internal transfers): \(INRFormatter.formatDecimal(netSubtotal)).
        Top \(sliced.count) shown:
        \(lines)
        """
    }
}

nonisolated struct AggregateSpendTool: Tool, Sendable {
    let name = "aggregate_spend"
    let description = "Compute exact INR net spend (gross expenses minus refunds, excluding internal transfers) grouped by category, merchant, account, or paymentMethod."

    let records: [ExpenseSnapshotRecord]
    let aliases: [AccountAliasSnapshot]
    let referenceDate: Date

    @Generable
    struct Arguments {
        @Guide(description: "Grouping key: category, merchant, account, or paymentMethod.")
        var groupBy: String

        @Guide(description: "0 for selected month, -1 for previous month. Ignored if daysBack > 0.")
        var monthOffset: Int

        @Guide(description: "Lookback days from referenceDate (e.g. 7 or 30), or 0 to use monthOffset.")
        var daysBack: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let calendar = Calendar.current
        let targetMonthDate = calendar.date(byAdding: .month, value: arguments.monthOffset, to: referenceDate) ?? referenceDate
        let cutoff = arguments.daysBack > 0
            ? (calendar.date(byAdding: .day, value: -arguments.daysBack, to: referenceDate) ?? referenceDate)
            : nil

        let scoped = records.filter { item in
            guard !item.isPendingApproval else { return false }
            if let cutoff {
                return item.date >= cutoff
            }
            return calendar.isDate(item.date, equalTo: targetMonthDate, toGranularity: .month)
        }

        var grossTotal: Decimal = 0
        var refundTotal: Decimal = 0
        var transferTotal: Decimal = 0
        var grossBuckets: [String: Decimal] = [:]
        var refundBuckets: [String: Decimal] = [:]
        var counts: [String: Int] = [:]

        let aliasLookup: [String: AccountAliasSnapshot] = Dictionary(
            aliases.map { (AccountKeyNormalizer.normalize($0.accountKey).uppercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let groupMode = arguments.groupBy.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for item in scoped {
            let bucketKey: String
            switch groupMode {
            case "merchant":
                bucketKey = item.merchant
            case "account", "card":
                let norm = AccountKeyNormalizer.normalize(item.accountHint)
                if norm.isEmpty {
                    bucketKey = "Unspecified Account"
                } else if let alias = aliasLookup[norm.uppercased()] {
                    bucketKey = "\(alias.displayName) (\(norm))"
                } else {
                    bucketKey = norm
                }
            case "paymentmethod", "method":
                bucketKey = item.paymentMethod.displayName
            default:
                bucketKey = item.categoryName
            }

            switch item.transactionKind {
            case .expense:
                grossTotal += item.amountDecimal
                grossBuckets[bucketKey, default: 0] += item.amountDecimal
                counts[bucketKey, default: 0] += 1
            case .refund:
                refundTotal += item.amountDecimal
                refundBuckets[bucketKey, default: 0] += item.amountDecimal
            case .internalTransfer:
                transferTotal += item.amountDecimal
            case .income:
                break
            }
        }

        let allKeys = Set(grossBuckets.keys).union(refundBuckets.keys)
        let sortedRows: [(key: String, net: Decimal, count: Int)] = allKeys.map { key in
            let net = max(Decimal.zero, (grossBuckets[key] ?? 0) - (refundBuckets[key] ?? 0))
            return (key, net, counts[key] ?? 0)
        }
        .filter { $0.net > 0 || $0.count > 0 }
        .sorted { $0.net > $1.net }

        let netTotal = max(Decimal.zero, grossTotal - refundTotal)
        let windowTitle = arguments.daysBack > 0
            ? "Last \(arguments.daysBack) days"
            : targetMonthDate.formatted(.dateTime.month(.wide).year())

        let breakdown = sortedRows.prefix(12).map { row in
            "- \(row.key): \(INRFormatter.formatDecimal(row.net)) (\(row.count) txns)"
        }.joined(separator: "\n")

        return """
        Window: \(windowTitle)
        Exact Net Spend: \(INRFormatter.formatDecimal(netTotal)) (Gross: \(INRFormatter.formatDecimal(grossTotal)), Refunds netted: \(INRFormatter.formatDecimal(refundTotal)), Excluded internal transfers: \(INRFormatter.formatDecimal(transferTotal)))
        Grouped by \(groupMode.isEmpty ? "category" : groupMode):
        \(breakdown.isEmpty ? "- None" : breakdown)
        """
    }
}

nonisolated struct BudgetStatusTool: Tool, Sendable {
    let name = "budget_and_milestone_status"
    let description = "Check overall monthly INR budget, per-category budgets, and credit card billing cycle / milestone progress."

    let records: [ExpenseSnapshotRecord]
    let categories: [CategorySnapshotRecord]
    let aliases: [AccountAliasSnapshot]
    let overallMonthlyBudget: Decimal
    let referenceDate: Date

    @Generable
    struct Arguments {
        @Guide(description: "Optional category name to inspect, or empty string for all.")
        var categoryName: String

        @Guide(description: "Optional card/account name or last-4 hint to inspect, or empty string for all.")
        var accountQuery: String
    }

    func call(arguments: Arguments) async throws -> String {
        let monthly = SpendingMath.monthlySpendSummary(
            expenses: records,
            categories: categories,
            monthDate: referenceDate
        )
        let remainingOverall = overallMonthlyBudget - monthly.netSpentDecimal

        let catNeedle = arguments.categoryName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let categoryLines = categories.compactMap { cat -> String? in
            guard cat.monthlyBudgetDecimal > 0 else { return nil }
            if !catNeedle.isEmpty && !cat.name.lowercased().contains(catNeedle) { return nil }
            let spent = monthly.categories.first(where: { $0.name == cat.name })?.netDecimal ?? 0
            let rem = cat.monthlyBudgetDecimal - spent
            let status = rem >= 0 ? "\(INRFormatter.formatDecimal(rem)) left" : "\(INRFormatter.formatDecimal(-rem)) over budget"
            return "- \(cat.name): \(INRFormatter.formatDecimal(spent)) / \(INRFormatter.formatDecimal(cat.monthlyBudgetDecimal)) (\(status))"
        }.joined(separator: "\n")

        let acctNeedle = arguments.accountQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let calendar = Calendar.current
        let accountLines = aliases.compactMap { alias -> String? in
            if !acctNeedle.isEmpty {
                let hay = "\(alias.displayName) \(alias.accountKey) \(alias.bankOrIssuer)".lowercased()
                guard hay.contains(acctNeedle) else { return nil }
            }
            let accountRecords = records.filter {
                !$0.isPendingApproval && AccountKeyNormalizer.matches($0.accountHint, alias.accountKey)
            }
            let cycle = SpendingMath.billingCycleWindow(startDay: alias.billingCycleStartDay, containing: referenceDate, calendar: calendar)
            let cycleSpend = SpendingMath.netSpend(in: accountRecords, from: cycle.start, toExclusive: cycle.endExclusive)
            var parts = ["Cycle (\(cycle.label)): \(INRFormatter.formatDecimal(cycleSpend))"]

            if alias.milestoneTargetDecimal > 0 {
                let mWindow = SpendingMath.milestoneWindow(
                    period: alias.milestonePeriod,
                    billingCycleStartDay: alias.billingCycleStartDay,
                    containing: referenceDate,
                    calendar: calendar
                )
                let mSpend = SpendingMath.netSpend(in: accountRecords, from: mWindow.start, toExclusive: mWindow.endExclusive)
                let rem = max(Decimal.zero, alias.milestoneTargetDecimal - mSpend)
                parts.append("\(alias.milestonePeriod.displayName) Milestone (\(mWindow.label)): \(INRFormatter.formatDecimal(mSpend)) / \(INRFormatter.formatDecimal(alias.milestoneTargetDecimal)) (\(INRFormatter.formatDecimal(rem)) to go)")
            }

            return "- \(alias.displayName) [\(alias.accountKey)]: " + parts.joined(separator: " | ")
        }.joined(separator: "\n")

        let overallStatus = remainingOverall >= 0
            ? "\(INRFormatter.formatDecimal(remainingOverall)) remaining"
            : "\(INRFormatter.formatDecimal(-remainingOverall)) over budget"

        return """
        Overall Monthly Budget: \(INRFormatter.formatDecimal(monthly.netSpentDecimal)) / \(INRFormatter.formatDecimal(overallMonthlyBudget)) (\(overallStatus))
        Category Budgets:
        \(categoryLines.isEmpty ? "- No category budgets matching filter" : categoryLines)
        Card Cycles & Milestones:
        \(accountLines.isEmpty ? "- No configured card billing cycles or milestones matching filter" : accountLines)
        """
    }
}

@MainActor
enum ExpenseInsightsService {
    static func answerQuestion(
        _ question: String,
        expenses: [Expense],
        aliases: [AccountAlias] = [],
        categories: [ExpenseCategory] = [],
        moneyBlocks: [MoneyBlock] = [],
        monthDate: Date
    ) async -> String {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Ask anything about your INR spending, budgets, blocked IPO mandates, or card milestones."
        }

        let recordSnapshots = SpendingQueryService.snapshots(from: expenses)
        let aliasSnapshots = SpendingQueryService.aliasSnapshots(from: aliases)
        let categorySnapshots = SpendingQueryService.categorySnapshots(from: categories)
        let budgetDouble = AppGroupDefaults.shared.object(forKey: AppGroupDefaults.monthlyBudgetKey) as? Double ?? 40000
        let budgetDecimal = SpendingMath.decimal(from: budgetDouble)

        let deterministicSummary = buildSpendingSummary(
            expenses: expenses,
            aliases: aliases,
            categories: categories,
            moneyBlocks: moneyBlocks,
            monthDate: monthDate
        )

        guard SystemLanguageModel.default.isAvailable else {
            return "Apple Intelligence isn't currently available on this device.\n\nHere is your exact local summary:\n\(deterministicSummary)"
        }

        let fetchTool = FetchTransactionsTool(records: recordSnapshots, referenceDate: monthDate)
        let aggregateTool = AggregateSpendTool(records: recordSnapshots, aliases: aliasSnapshots, referenceDate: monthDate)
        let budgetTool = BudgetStatusTool(
            records: recordSnapshots,
            categories: categorySnapshots,
            aliases: aliasSnapshots,
            overallMonthlyBudget: budgetDecimal,
            referenceDate: monthDate
        )

        let monthTitle = monthDate.formatted(.dateTime.month(.wide).year())
        let instructions = """
        You are an on-device personal INR finance assistant.
        Selected month is \(monthTitle).
        ALWAYS use the provided tools (`fetch_transactions`, `aggregate_spend`, `budget_and_milestone_status`) to fetch exact numbers before answering.
        Never guess or invent numbers. Net spend excludes internal transfers and subtracts refunds. Format amounts in INR (₹). Keep answers clear and concise.
        """

        do {
            let session = LanguageModelSession(
                model: .default,
                tools: [fetchTool, aggregateTool, budgetTool],
                instructions: instructions
            )
            let response = try await session.respond(to: trimmed)
            return response.content
        } catch {
            return "Could not run Apple Intelligence right now (\(error.localizedDescription)).\n\nExact local summary:\n\(deterministicSummary)"
        }
    }

    static func buildSpendingSummary(
        expenses: [Expense],
        aliases: [AccountAlias] = [],
        categories: [ExpenseCategory] = [],
        moneyBlocks: [MoneyBlock] = [],
        monthDate: Date
    ) -> String {
        let monthly = SpendingQueryService.monthlySpendSummary(
            expenses: expenses,
            categories: categories,
            monthDate: monthDate
        )

        let calendar = Calendar.current
        let monthApprovedExpenses = expenses.filter {
            !$0.isPendingApproval
                && $0.transactionKind == .expense
                && calendar.isDate($0.date, equalTo: monthDate, toGranularity: .month)
        }

        var byMerchant: [String: Decimal] = [:]
        var byMethod: [String: Decimal] = [:]
        for item in monthApprovedExpenses {
            let dec = SpendingQueryService.decimal(from: item.amount)
            byMerchant[item.merchant, default: 0] += dec
            byMethod[item.paymentMethod.displayName, default: 0] += dec
        }

        let accountSummaries = SpendingQueryService.summarizeAccounts(
            expenses: expenses,
            aliases: aliases,
            moneyBlocks: moneyBlocks,
            monthDate: monthDate
        )

        let activeBlocks = moneyBlocks.filter(\.isActive)
        let totalBlocked = SpendingQueryService.totalActiveBlockedAmount(in: moneyBlocks)
        let activeBlockLines = activeBlocks.map { block in
            let acct = block.accountHint.isEmpty ? "Unspecified Account" : block.accountHint
            return "- \(block.title): \(INRFormatter.format(block.amount)) in \(acct)"
        }
        .joined(separator: "\n")

        let topCategories = monthly.categories
            .map { "- \($0.name): \(INRFormatter.formatDecimal($0.netDecimal))" }
            .joined(separator: "\n")

        let topMerchants = byMerchant
            .sorted { $0.value > $1.value }
            .prefix(8)
            .map { "- \($0.key): \(INRFormatter.formatDecimal($0.value))" }
            .joined(separator: "\n")

        let paymentBreakdown = byMethod
            .sorted { $0.value > $1.value }
            .map { "- \($0.key): \(INRFormatter.formatDecimal($0.value))" }
            .joined(separator: "\n")

        let accountBreakdown = accountSummaries
            .map { summary in
                let keyNote = summary.isUnassigned ? "" : " [\(summary.normalizedKey)]"
                var line = "- \(summary.displayName)\(keyNote): \(INRFormatter.format(summary.totalSpent)) (\(summary.transactionCount) txns)"
                if summary.hasBlockedFunds {
                    line += " • Blocked: \(INRFormatter.format(summary.blockedAmount)) (\(summary.activeBlockCount) active)"
                }
                if let cycleSpent = summary.billingCycleSpent, let cycleLabel = summary.billingCycleLabel {
                    line += " • Cycle (\(cycleLabel)): \(INRFormatter.format(cycleSpent))"
                }
                if summary.hasMilestone {
                    line += " • Milestone: \(INRFormatter.format(summary.milestoneSpent))/\(INRFormatter.format(summary.milestoneTarget))"
                }
                return line
            }
            .joined(separator: "\n")

        let monthTitle = monthDate.formatted(.dateTime.month(.wide).year())
        return """
        Month: \(monthTitle)
        Net Approved Spend: \(INRFormatter.formatDecimal(monthly.netSpentDecimal)) across \(monthly.expenseCount) expenses (Refunds netted: \(INRFormatter.formatDecimal(monthly.refundsNettedDecimal)), Internal transfers excluded: \(INRFormatter.formatDecimal(monthly.internalTransfersDecimal)))
        Active Blocked Funds (Mandates/IPO): \(INRFormatter.format(totalBlocked)) across \(activeBlocks.count) active holds
        \(activeBlockLines.isEmpty ? "" : activeBlockLines + "\n")By Category:
        \(topCategories.isEmpty ? "- None" : topCategories)
        By Card & Account:
        \(accountBreakdown.isEmpty ? "- None" : accountBreakdown)
        Top Merchants:
        \(topMerchants.isEmpty ? "- None" : topMerchants)
        By Payment Method:
        \(paymentBreakdown.isEmpty ? "- None" : paymentBreakdown)
        """
    }
}
