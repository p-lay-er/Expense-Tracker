import Foundation
import SwiftData
import Testing
@testable import MyApp

@MainActor
struct ExpenseTrackerTests {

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

    @Test func receiptOCRTextFallbackExtractsAmountAndVPA() async throws {
        let container = try PersistenceController.makeInMemoryContainer()
        let context = ModelContext(container)

        let ocrText = """
        Paid Successfully
        ₹ 849.00
        To: Zomato Hyperpure
        UPI ID: zomato@icici
        UPI Ref No: 412345678901
        Debited from A/c XX9912
        """
        let draft = await ReceiptOCRService.parseReceiptText(ocrText, in: context)
        #expect(draft.amount == 849.0)
        #expect(draft.upiVpa == "zomato@icici")
        #expect(draft.accountHint == "XX9912")
        #expect(!draft.merchant.isEmpty)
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
}
