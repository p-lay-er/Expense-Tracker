import Foundation
import SwiftData
import Testing
@testable import The_tracker

@MainActor
struct TheTrackerTests {

    @Test func inrFormattingAndSignedAmounts() {
        let formatted = INRFormatter.format(123456)
        #expect(formatted.contains("1,23,456"))
        #expect(formatted.contains("₹"))

        let decimalFormatted = INRFormatter.formatDecimal(Decimal(string: "1549.50")!)
        #expect(decimalFormatted.contains("1,549.5"))

        let refundSigned = INRFormatter.formatSigned(250, kind: .refund)
        #expect(refundSigned.hasPrefix("+"))

        let transferSigned = INRFormatter.formatSigned(5000, kind: .internalTransfer)
        #expect(!transferSigned.hasPrefix("+"))
        #expect(!transferSigned.hasPrefix("-"))
    }

    @Test func exactDecimalNetSpendAndTransferExclusion() {
        let now = Date()
        let cal = Calendar.current
        let monthStart = cal.dateInterval(of: .month, for: now)!.start
        let monthEnd = cal.dateInterval(of: .month, for: now)!.end

        let records: [ExpenseSnapshotRecord] = [
            ExpenseSnapshotRecord(
                id: UUID(), amountDecimal: Decimal(string: "100.10")!, merchant: "Swiggy", rawMerchant: "SWIGGY",
                upiVpa: "swiggy@axb", linkedTransactionID: nil, date: now, transactionKind: .expense,
                paymentMethod: .upi, accountHint: "XX1234", categoryName: "Food & Dining", notes: "",
                isPendingApproval: false, source: .shortcutAutomation
            ),
            ExpenseSnapshotRecord(
                id: UUID(), amountDecimal: Decimal(string: "200.20")!, merchant: "Zomato", rawMerchant: "ZOMATO",
                upiVpa: "", linkedTransactionID: nil, date: now, transactionKind: .expense,
                paymentMethod: .creditCard, accountHint: "XX4821", categoryName: "Food & Dining", notes: "",
                isPendingApproval: false, source: .shortcutAutomation
            ),
            ExpenseSnapshotRecord(
                id: UUID(), amountDecimal: Decimal(string: "50.30")!, merchant: "Zomato Refund", rawMerchant: "ZOMATO",
                upiVpa: "", linkedTransactionID: nil, date: now, transactionKind: .refund,
                paymentMethod: .creditCard, accountHint: "XX4821", categoryName: "Food & Dining", notes: "",
                isPendingApproval: false, source: .shortcutAutomation
            ),
            ExpenseSnapshotRecord(
                id: UUID(), amountDecimal: Decimal(string: "15000.00")!, merchant: "HDFC CC Bill", rawMerchant: "CRED",
                upiVpa: "", linkedTransactionID: nil, date: now, transactionKind: .internalTransfer,
                paymentMethod: .bankTransfer, accountHint: "XX1234", categoryName: "Transfer & Other", notes: "",
                isPendingApproval: false, source: .shortcutAutomation
            ),
            ExpenseSnapshotRecord(
                id: UUID(), amountDecimal: Decimal(string: "999.00")!, merchant: "Pending Item", rawMerchant: "",
                upiVpa: "", linkedTransactionID: nil, date: now, transactionKind: .expense,
                paymentMethod: .upi, accountHint: "", categoryName: "Shopping", notes: "",
                isPendingApproval: true, source: .shortcutAutomation
            )
        ]

        let approved = records.filter { !$0.isPendingApproval }
        let net = SpendingMath.netSpend(in: approved, from: monthStart, toExclusive: monthEnd)
        #expect(net == Decimal(string: "250.00")!)
    }

    @Test func billingCycleAndMilestoneWindows() {
        var components = DateComponents()
        components.year = 2026
        components.month = 5
        components.day = 10
        let cal = Calendar(identifier: .gregorian)
        let may10 = cal.date(from: components)!

        // Cycle starts on 15th -> May 10 belongs to April 15 .. May 15
        let cycle = SpendingMath.billingCycleWindow(startDay: 15, containing: may10, calendar: cal)
        let startDay = cal.component(.day, from: cycle.start)
        let startMonth = cal.component(.month, from: cycle.start)
        #expect(startDay == 15)
        #expect(startMonth == 4)

        let annual = SpendingMath.milestoneWindow(period: .annual, billingCycleStartDay: 1, containing: may10, calendar: cal)
        #expect(cal.component(.month, from: annual.start) == 1)
        #expect(cal.component(.year, from: annual.start) == 2026)
    }

    @Test func vpaExtractionAndMerchantAliasResolution() {
        let sms = "Rs.450.00 debited from A/c XX4821 on 15-05-26 to VPA swiggyupi@axb (UPI Ref 613512345678)."
        let vpa = MerchantAliasResolver.extractUpiVpa(from: sms)
        #expect(vpa == "swiggyupi@axb")

        let aliases = [
            MerchantAliasSnapshot(id: UUID(), pattern: "swiggy", normalizedName: "Swiggy", defaultCategoryName: "Food & Dining", isSeed: true),
            MerchantAliasSnapshot(id: UUID(), pattern: "swiggyupi@axb", normalizedName: "Swiggy Instamart", defaultCategoryName: "Groceries", isSeed: false)
        ]
        let resolved = MerchantAliasResolver.resolve(rawMerchant: "swiggyupi@axb", upiVpa: vpa, message: sms, aliases: aliases)
        #expect(resolved.merchant == "Swiggy Instamart")
        #expect(resolved.categoryName == "Groceries")
    }

    @Test func transferDeduplicationAndRefundLinking() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        let baseDate = Date()

        let firstReport = await MessageIngestionCoordinator.ingest(
            message: "Rs.12,500.00 debited from A/c XX4821 for CRED Club CC bill payment Ref 556677",
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: baseDate,
            in: context,
            recordStats: false
        )
        #expect(firstReport.outcome == .loggedApproved || firstReport.outcome == .queuedForApproval)

        let secondReport = await MessageIngestionCoordinator.ingest(
            message: "Payment of Rs.12,500.00 received towards your HDFC Credit Card XX1359",
            sender: "HDFCCC",
            source: .shortcutAutomation,
            date: baseDate.addingTimeInterval(180),
            in: context,
            recordStats: false
        )
        #expect(secondReport.outcome == .loggedApproved || secondReport.outcome == .queuedForApproval)

        let all = try context.fetch(FetchDescriptor<Expense>())
        let transfers = all.filter { $0.transactionKind == .internalTransfer }
        #expect(transfers.count >= 1)
    }

    @Test func csvAndXlsxExportsAreValidFiles() throws {
        let now = Date()
        let records = [
            ExpenseSnapshotRecord(
                id: UUID(),
                amountDecimal: Decimal(string: "599.00")!,
                merchant: "Swiggy, Inc.",
                rawMerchant: "SWIGGY",
                upiVpa: "swiggy@axb",
                linkedTransactionID: nil,
                date: now,
                transactionKind: .expense,
                paymentMethod: .upi,
                accountHint: "XX4821",
                categoryName: "Food & Dining",
                notes: "Dinner \"test\"",
                isPendingApproval: false,
                source: .manual
            )
        ]

        let csvData = ExpenseExporterService.buildCSVData(records: records, aliases: [])
        #expect(csvData.prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        let csvString = String(data: csvData.dropFirst(3), encoding: .utf8) ?? ""
        #expect(csvString.contains("\"Swiggy, Inc.\""))
        #expect(csvString.contains("Food & Dining"))

        let xlsxConfig = ExportFilterConfig(
            startDate: Calendar.current.date(byAdding: .day, value: -7, to: now)!,
            endDate: now,
            includePending: true,
            includeInternalTransfers: true,
            format: .xlsx,
            fileLabel: "Test_Export"
        )
        let url = try ExpenseExporterService.generateExportFile(records: records, aliases: [], config: xlsxConfig)
        let xlsxData = try Data(contentsOf: url)
        #expect(xlsxData.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))
        let rawAscii = String(decoding: xlsxData, as: UTF8.self)
        #expect(rawAscii.contains("xl/worksheets/sheet1.xml"))
        #expect(rawAscii.contains("xl/worksheets/sheet2.xml"))
        try? FileManager.default.removeItem(at: url)
    }

    @Test func refundLinkingLinksOriginalAndInheritsCategory() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)
        PersistenceController.shared.seedDefaultMerchantAliasesIfNeeded(in: context)

        let purchaseDate = Date().addingTimeInterval(-3 * 86_400)
        let original = Expense(
            amount: 1299,
            merchant: "Amazon",
            rawMerchant: "AMAZON SELLER SERVICES",
            date: purchaseDate,
            transactionKind: .expense,
            paymentMethod: .creditCard,
            accountHint: "XX1359",
            categoryName: "Shopping",
            approvalStatus: .approved,
            source: .manual
        )
        context.insert(original)
        try context.save()

        let refundReport = await MessageIngestionCoordinator.ingest(
            message: "Refund of Rs.1,299.00 from Amazon credited to your HDFC Credit Card XX1359",
            sender: "HDFCCC",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(refundReport.outcome == .loggedApproved || refundReport.outcome == .queuedForApproval)

        let expenses = try context.fetch(FetchDescriptor<Expense>())
        let refund = expenses.first { $0.transactionKind == .refund }
        #expect(refund != nil)
        #expect(refund?.linkedTransactionID == original.id)
        #expect(refund?.categoryName == "Shopping")
    }

    @Test func inMemoryContainerSeedsCategoriesAndMerchantAliases() throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)

        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)
        PersistenceController.shared.seedDefaultMerchantAliasesIfNeeded(in: context)

        let categories = try context.fetch(FetchDescriptor<ExpenseCategory>())
        let aliases = try context.fetch(FetchDescriptor<MerchantAlias>())
        #expect(categories.count == ExpenseCategory.defaultSeeds.count)
        #expect(aliases.count == MerchantAlias.defaultSeeds.count)
    }

    @MainActor
    @Test func ipoMandateBlockAndUnblockLifecycle() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let blockSMS = "Rs.14,960.00 has been blocked in A/c XX4821 for IPO mandate Bajaj Housing Finance UMN991122. Amt will be debited upon allotment."
        let blockReport = await MessageIngestionCoordinator.ingest(
            message: blockSMS,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(blockReport.outcome == .moneyBlocked)

        var blocks = try context.fetch(FetchDescriptor<MoneyBlock>())
        var expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(blocks.count == 1)
        #expect(expenses.isEmpty)
        #expect(blocks.first?.status == .blocked)
        #expect(blocks.first?.amount == 14960)
        #expect(blocks.first?.accountHint == "XX4821")
        #expect(blocks.first?.mandateReference == "991122")

        let summaries = SpendingQueryService.summarizeAccounts(
            expenses: expenses,
            aliases: [],
            moneyBlocks: blocks,
            monthDate: Date()
        )
        #expect(summaries.count == 1)
        #expect(summaries.first?.normalizedKey == "XX4821")
        #expect(summaries.first?.blockedAmount == 14960)
        #expect(summaries.first?.totalSpent == 0)

        let duplicateReport = await MessageIngestionCoordinator.ingest(
            message: blockSMS,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(duplicateReport.outcome == .skippedDuplicate)

        let unblockSMS = "Rs.14,960.00 unblocked in A/c XX4821 as IPO mandate UMN991122 was revoked due to no allotment."
        let unblockReport = await MessageIngestionCoordinator.ingest(
            message: unblockSMS,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(unblockReport.outcome == .moneyUnblocked)

        blocks = try context.fetch(FetchDescriptor<MoneyBlock>())
        expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(blocks.count == 1)
        #expect(blocks.first?.status == .unblocked)
        #expect(expenses.isEmpty)
        #expect(SpendingQueryService.totalActiveBlockedAmount(in: blocks) == 0)
    }

    @MainActor
    @Test func ipoMandatePartialAllotmentDeduction() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let blockReport = await MessageIngestionCoordinator.ingest(
            message: "INR 14,960.00 blocked in HDFC Bank A/c XX4821 for IPO mandate Hyundai Motor UMN882211.",
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(blockReport.outcome == .moneyBlocked)

        let deductReport = await MessageIngestionCoordinator.ingest(
            message: "Partial allotment: Rs.7,480.00 debited from blocked amt in A/c XX4821 for IPO mandate UMN882211. Remaining Rs.7,480.00 unblocked.",
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(deductReport.outcome == .moneyBlockDeducted)

        let blocks = try context.fetch(FetchDescriptor<MoneyBlock>())
        let expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(blocks.count == 1)
        #expect(blocks.first?.status == .deducted)
        #expect(blocks.first?.deductedAmount == 7480)
        #expect(blocks.first?.releasedAmount == 7480)
        #expect(blocks.first?.linkedExpenseID != nil)
        #expect(expenses.count == 1)
        #expect(expenses.first?.amount == 7480)
        #expect(expenses.first?.accountHint == "XX4821")
        #expect(expenses.first?.id == blocks.first?.linkedExpenseID)
    }

    @MainActor
    @Test func cardDebitWithBlockDisclaimerIsNotMoneyBlock() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let report = await MessageIngestionCoordinator.ingest(
            message: "Rs.858 spent on HDFC Bank Card x1359 at ZEPTOMA12276812 on 2026-12-12:17:46:03.Not U? To Block & Reissue Call 18002586161/SMS BLOCK CC 1359 to 7308080808",
            sender: "HDFCBK-S",
            source: .shortcutAutomation,
            date: Date(),
            in: context,
            recordStats: false
        )
        #expect(report.outcome == .loggedApproved || report.outcome == .queuedForApproval)

        let blocks = try context.fetch(FetchDescriptor<MoneyBlock>())
        let expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(blocks.isEmpty)
        #expect(expenses.count == 1)
        #expect(expenses.first?.amount == 858)
    }

    @MainActor
    @Test func simultaneousThreeAppSelfTransferExcludesAllThreeTransactions() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let now = Date()
        let gpayHdfcDebit = "Paid ₹5,000.00 from HDFC Bank A/c XX4821 via GPay UPI Ref 635012345678"
        let kotakCredit = "Rs.5,000.00 credited to Kotak Bank A/c XX9910 on 15-12-26 via UPI Ref 635012345678"
        let growwCredit = "₹5,000.00 added to Groww via Kotak Bank UPI Ref 635012345678"

        async let r1 = MessageIngestionCoordinator.ingest(
            message: gpayHdfcDebit,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: now,
            in: context,
            recordStats: false
        )
        async let r2 = MessageIngestionCoordinator.ingest(
            message: kotakCredit,
            sender: "KOTAKB",
            source: .shortcutAutomation,
            date: now.addingTimeInterval(0.2),
            in: context,
            recordStats: false
        )
        async let r3 = MessageIngestionCoordinator.ingest(
            message: growwCredit,
            sender: "GROWW",
            source: .shortcutAutomation,
            date: now.addingTimeInterval(0.4),
            in: context,
            recordStats: false
        )

        let reports = await [r1, r2, r3]
        #expect(reports.contains { $0.outcome == .selfTransferCancelled })

        let expenses = try context.fetch(FetchDescriptor<Expense>())
        let arrivals = try context.fetch(FetchDescriptor<MessageArrivalRecord>())
        #expect(expenses.isEmpty)
        #expect(arrivals.count == 3)
        #expect(arrivals.allSatisfy { $0.resolvedAsSelfTransfer && $0.linkedExpenseID == nil })
    }

    @MainActor
    @Test func selfTransferReverseArrivalOrderCreditsBeforeDebitExcludesAllThree() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let t0 = Date()
        let kotakReport = await MessageIngestionCoordinator.ingest(
            message: "INR 3,200.00 credited to Kotak Bank A/c XX9910 via UPI Ref 635098765432",
            sender: "KOTAKB",
            source: .shortcutAutomation,
            date: t0,
            in: context,
            recordStats: false
        )
        #expect(kotakReport.outcome == .loggedApproved || kotakReport.outcome == .queuedForApproval)

        let growwReport = await MessageIngestionCoordinator.ingest(
            message: "Received ₹3,200.00 in Groww (Kotak A/c XX9910) UPI Ref 635098765432",
            sender: "GROWW",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(1),
            in: context,
            recordStats: false
        )
        #expect(growwReport.outcome == .skippedDuplicate)

        let gpayDebitReport = await MessageIngestionCoordinator.ingest(
            message: "Rs.3,200.00 debited from HDFC Bank A/c XX4821 via GPay UPI Ref 635098765432",
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(300),
            in: context,
            recordStats: false
        )
        #expect(gpayDebitReport.outcome == .selfTransferCancelled)

        let expenses = try context.fetch(FetchDescriptor<Expense>())
        let arrivals = try context.fetch(FetchDescriptor<MessageArrivalRecord>())
        #expect(expenses.isEmpty)
        #expect(arrivals.count == 3)
        #expect(arrivals.allSatisfy { $0.resolvedAsSelfTransfer && $0.linkedExpenseID == nil })
    }

    @MainActor
    @Test func twoSameAmountTransfersWithDifferentRefsOrTimesDoNotCollide() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let t0 = Date()
        // Same first 40+ alphanumeric characters ("rs250000debitedfromhdfcbankacxx4821forkotaktransfer")
        let firstTransfer = "Rs.2,500.00 debited from HDFC Bank A/c XX4821 for Kotak transfer UPI Ref 635011111111"
        let secondTransfer = "Rs.2,500.00 debited from HDFC Bank A/c XX4821 for Kotak transfer UPI Ref 635022222222"

        let firstReport = await MessageIngestionCoordinator.ingest(
            message: firstTransfer,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0,
            in: context,
            recordStats: false
        )
        let secondReport = await MessageIngestionCoordinator.ingest(
            message: secondTransfer,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(2),
            in: context,
            recordStats: false
        )
        // Re-delivery of exact second transfer within 12h should still deduplicate
        let duplicateOfSecond = await MessageIngestionCoordinator.ingest(
            message: secondTransfer,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(3),
            in: context,
            recordStats: false
        )

        #expect(firstReport.outcome != .skippedDuplicate)
        #expect(secondReport.outcome != .skippedDuplicate)
        #expect(duplicateOfSecond.outcome == .skippedDuplicate)

        // Two same-amount alerts without a UPI reference 90s apart should also both log
        let noRefAlert = "Rs.1,100.00 debited from HDFC Bank A/c XX4821 at Coffee Shop"
        let noRefFirst = await MessageIngestionCoordinator.ingest(
            message: noRefAlert,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(10),
            in: context,
            recordStats: false
        )
        let noRefSecond = await MessageIngestionCoordinator.ingest(
            message: noRefAlert,
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(100),
            in: context,
            recordStats: false
        )
        #expect(noRefFirst.outcome != .skippedDuplicate)
        #expect(noRefSecond.outcome != .skippedDuplicate)

        let expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(expenses.count == 4)
        let refs = Set(expenses.map(\.upiReference))
        #expect(refs.contains("635011111111"))
        #expect(refs.contains("635022222222"))
    }

    @MainActor
    @Test func outsideTwelveHourWindowDoesNotCancelOppositeLeg() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)
        PersistenceController.shared.seedDefaultCategoriesIfNeeded(in: context)

        let t0 = Date()
        _ = await MessageIngestionCoordinator.ingest(
            message: "Rs.900.00 debited from HDFC Bank A/c XX4821 via UPI Ref 635077778888",
            sender: "HDFCBK",
            source: .shortcutAutomation,
            date: t0,
            in: context,
            recordStats: false
        )

        let laterReport = await MessageIngestionCoordinator.ingest(
            message: "Rs.900.00 credited to Kotak Bank A/c XX9910 via UPI Ref 635077778888",
            sender: "KOTAKB",
            source: .shortcutAutomation,
            date: t0.addingTimeInterval(13 * 3600),
            in: context,
            recordStats: false
        )
        #expect(laterReport.outcome != .selfTransferCancelled)

        let expenses = try context.fetch(FetchDescriptor<Expense>())
        #expect(expenses.count == 2)
    }
}
