import Foundation

nonisolated enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case xlsx
    case csv

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xlsx: return "Excel (.xlsx)"
        case .csv: return "CSV (.csv)"
        }
    }

    var fileExtension: String { rawValue }
}

nonisolated enum ExportScopeMode: String, CaseIterable, Identifiable, Sendable {
    case currentMonth
    case specificMonth
    case customRange

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .currentMonth: return "Current Month"
        case .specificMonth: return "Selected Month"
        case .customRange: return "Custom Date Range"
        }
    }
}

nonisolated struct ExportFilterConfig: Sendable {
    var startDate: Date
    var endDate: Date
    var includePending: Bool
    var includeInternalTransfers: Bool
    var format: ExportFormat
    var fileLabel: String
}

nonisolated enum ExpenseExporterService {
    static func generateExportFile(
        records: [ExpenseSnapshotRecord],
        aliases: [AccountAliasSnapshot],
        config: ExportFilterConfig
    ) throws -> URL {
        let filtered = filterRecords(records: records, config: config)
        let sanitizedLabel = sanitizeFilename(config.fileLabel.isEmpty ? "Expense_Report" : config.fileLabel)
        let filename = "\(sanitizedLabel).\(config.format.fileExtension)"
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

        let data: Data
        switch config.format {
        case .csv:
            data = buildCSVData(records: filtered, aliases: aliases)
        case .xlsx:
            data = buildXLSXData(records: filtered, aliases: aliases, config: config)
        }

        try data.write(to: outputURL, options: [.atomic])
        return outputURL
    }

    static func filterRecords(
        records: [ExpenseSnapshotRecord],
        config: ExportFilterConfig
    ) -> [ExpenseSnapshotRecord] {
        let calendar = Calendar.current
        let lowerBound = calendar.startOfDay(for: min(config.startDate, config.endDate))
        let upperDayStart = calendar.startOfDay(for: max(config.startDate, config.endDate))
        let upperExclusive = calendar.date(byAdding: .day, value: 1, to: upperDayStart) ?? max(config.startDate, config.endDate)

        return records.filter { item in
            if !config.includePending && item.isPendingApproval {
                return false
            }
            if !config.includeInternalTransfers && item.transactionKind == .internalTransfer {
                return false
            }
            return item.date >= lowerBound && item.date < upperExclusive
        }
        .sorted { $0.date > $1.date }
    }

    // MARK: - CSV (UTF-8 with BOM for Excel compatibility)

    static func buildCSVData(
        records: [ExpenseSnapshotRecord],
        aliases: [AccountAliasSnapshot]
    ) -> Data {
        let aliasMap = makeAliasMap(aliases: aliases)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_IN")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        var lines: [String] = [
            [
                "Date",
                "Merchant",
                "Raw Merchant",
                "UPI VPA",
                "Type",
                "Category",
                "Amount (INR)",
                "Payment Method",
                "Account Key",
                "Account Name",
                "Status",
                "Source",
                "Linked ID",
                "Notes"
            ].map(csvEscape).joined(separator: ",")
        ]

        for item in records {
            let normKey = AccountKeyNormalizer.normalize(item.accountHint)
            let acctName = aliasMap[normKey.uppercased()]?.displayName ?? ""
            let row = [
                dateFormatter.string(from: item.date),
                item.merchant,
                item.rawMerchant,
                item.upiVpa,
                item.transactionKind.displayName,
                item.categoryName,
                NSDecimalNumber(decimal: item.amountDecimal).stringValue,
                item.paymentMethod.displayName,
                normKey,
                acctName,
                item.isPendingApproval ? "Pending Approval" : "Approved",
                item.source.displayName,
                item.linkedTransactionID?.uuidString ?? "",
                item.notes
            ].map(csvEscape).joined(separator: ",")
            lines.append(row)
        }

        var data = Data([0xEF, 0xBB, 0xBF]) // UTF-8 BOM
        data.append(Data(lines.joined(separator: "\r\n").utf8))
        return data
    }

    private static func csvEscape(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        if needsQuotes {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    // MARK: - XLSX (OpenXML Two-Sheet Workbook in Stored PKZIP)

    static func buildXLSXData(
        records: [ExpenseSnapshotRecord],
        aliases: [AccountAliasSnapshot],
        config: ExportFilterConfig
    ) -> Data {
        let sheet1XML = buildTransactionsSheetXML(records: records, aliases: aliases)
        let sheet2XML = buildCategorySummarySheetXML(records: records, config: config)

        let entries: [(path: String, data: Data)] = [
            ("[Content_Types].xml", Data(contentTypesXML.utf8)),
            ("_rels/.rels", Data(rootRelsXML.utf8)),
            ("xl/workbook.xml", Data(workbookXML.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRelsXML.utf8)),
            ("xl/styles.xml", Data(stylesXML.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet1XML.utf8)),
            ("xl/worksheets/sheet2.xml", Data(sheet2XML.utf8))
        ]

        return StoredZipBuilder.buildArchive(entries: entries)
    }

    private static func buildTransactionsSheetXML(
        records: [ExpenseSnapshotRecord],
        aliases: [AccountAliasSnapshot]
    ) -> String {
        let aliasMap = makeAliasMap(aliases: aliases)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_IN")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        var rowsXML = ""
        let headers = [
            "Date", "Merchant", "Raw Merchant", "UPI VPA", "Type",
            "Category", "Amount (INR)", "Payment Method", "Account",
            "Status", "Source", "Notes"
        ]
        rowsXML += xmlRow(index: 1, cells: headers.enumerated().map { col, title in
            .inlineString(col: col + 1, value: title, style: 1)
        })

        for (idx, item) in records.enumerated() {
            let rowNumber = idx + 2
            let normKey = AccountKeyNormalizer.normalize(item.accountHint)
            let acctLabel: String
            if let alias = aliasMap[normKey.uppercased()] {
                acctLabel = "\(alias.displayName) (\(normKey))"
            } else {
                acctLabel = normKey
            }

            let signedAmount: Decimal
            switch item.transactionKind {
            case .expense: signedAmount = item.amountDecimal
            case .refund: signedAmount = -item.amountDecimal
            case .income, .internalTransfer: signedAmount = item.amountDecimal
            }

            let cells: [XLSXCell] = [
                .inlineString(col: 1, value: dateFormatter.string(from: item.date), style: 0),
                .inlineString(col: 2, value: item.merchant, style: 0),
                .inlineString(col: 3, value: item.rawMerchant, style: 0),
                .inlineString(col: 4, value: item.upiVpa, style: 0),
                .inlineString(col: 5, value: item.transactionKind.displayName, style: 0),
                .inlineString(col: 6, value: item.categoryName, style: 0),
                .number(col: 7, value: NSDecimalNumber(decimal: signedAmount).doubleValue, style: 2),
                .inlineString(col: 8, value: item.paymentMethod.displayName, style: 0),
                .inlineString(col: 9, value: acctLabel, style: 0),
                .inlineString(col: 10, value: item.isPendingApproval ? "Pending" : "Approved", style: 0),
                .inlineString(col: 11, value: item.source.displayName, style: 0),
                .inlineString(col: 12, value: item.notes, style: 0)
            ]
            rowsXML += xmlRow(index: rowNumber, cells: cells)
        }

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <cols>
            <col min="1" max="1" width="18" customWidth="1"/>
            <col min="2" max="4" width="24" customWidth="1"/>
            <col min="5" max="6" width="18" customWidth="1"/>
            <col min="7" max="7" width="16" customWidth="1"/>
            <col min="8" max="12" width="18" customWidth="1"/>
          </cols>
          <sheetData>
        \(rowsXML)
          </sheetData>
        </worksheet>
        """
    }

    private static func buildCategorySummarySheetXML(
        records: [ExpenseSnapshotRecord],
        config: ExportFilterConfig
    ) -> String {
        var grossByCategory: [String: Decimal] = [:]
        var refundByCategory: [String: Decimal] = [:]
        var countByCategory: [String: Int] = [:]
        var totalGross: Decimal = 0
        var totalRefunds: Decimal = 0
        var totalTransfers: Decimal = 0

        for item in records where !item.isPendingApproval {
            switch item.transactionKind {
            case .expense:
                totalGross += item.amountDecimal
                grossByCategory[item.categoryName, default: 0] += item.amountDecimal
                countByCategory[item.categoryName, default: 0] += 1
            case .refund:
                totalRefunds += item.amountDecimal
                refundByCategory[item.categoryName, default: 0] += item.amountDecimal
            case .internalTransfer:
                totalTransfers += item.amountDecimal
            case .income:
                break
            }
        }

        let categories = Set(grossByCategory.keys).union(refundByCategory.keys).sorted { lhs, rhs in
            let netL = (grossByCategory[lhs] ?? 0) - (refundByCategory[lhs] ?? 0)
            let netR = (grossByCategory[rhs] ?? 0) - (refundByCategory[rhs] ?? 0)
            return netL > netR
        }

        var rowsXML = ""
        rowsXML += xmlRow(index: 1, cells: [
            .inlineString(col: 1, value: "Category", style: 1),
            .inlineString(col: 2, value: "Gross Spend (INR)", style: 1),
            .inlineString(col: 3, value: "Refunds (INR)", style: 1),
            .inlineString(col: 4, value: "Net Spend (INR)", style: 1),
            .inlineString(col: 5, value: "Expense Count", style: 1)
        ])

        var rowIdx = 2
        for cat in categories {
            let gross = grossByCategory[cat] ?? 0
            let refunds = refundByCategory[cat] ?? 0
            let net = max(Decimal.zero, gross - refunds)
            let count = countByCategory[cat] ?? 0

            rowsXML += xmlRow(index: rowIdx, cells: [
                .inlineString(col: 1, value: cat, style: 0),
                .number(col: 2, value: NSDecimalNumber(decimal: gross).doubleValue, style: 2),
                .number(col: 3, value: NSDecimalNumber(decimal: refunds).doubleValue, style: 2),
                .number(col: 4, value: NSDecimalNumber(decimal: net).doubleValue, style: 2),
                .number(col: 5, value: Double(count), style: 0)
            ])
            rowIdx += 1
        }

        let netTotal = max(Decimal.zero, totalGross - totalRefunds)
        rowsXML += xmlRow(index: rowIdx + 1, cells: [
            .inlineString(col: 1, value: "Total Net Spend", style: 1),
            .number(col: 2, value: NSDecimalNumber(decimal: totalGross).doubleValue, style: 2),
            .number(col: 3, value: NSDecimalNumber(decimal: totalRefunds).doubleValue, style: 2),
            .number(col: 4, value: NSDecimalNumber(decimal: netTotal).doubleValue, style: 2),
            .number(col: 5, value: Double(records.filter { !$0.isPendingApproval && $0.transactionKind == .expense }.count), style: 1)
        ])

        if totalTransfers > 0 {
            rowsXML += xmlRow(index: rowIdx + 2, cells: [
                .inlineString(col: 1, value: "Excluded Internal Transfers", style: 0),
                .number(col: 2, value: NSDecimalNumber(decimal: totalTransfers).doubleValue, style: 2)
            ])
        }

        let rangeLabel = "\(config.startDate.formatted(.dateTime.day().month().year())) – \(config.endDate.formatted(.dateTime.day().month().year()))"
        rowsXML += xmlRow(index: rowIdx + 3, cells: [
            .inlineString(col: 1, value: "Export Window", style: 0),
            .inlineString(col: 2, value: rangeLabel, style: 0)
        ])

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <cols>
            <col min="1" max="1" width="24" customWidth="1"/>
            <col min="2" max="5" width="18" customWidth="1"/>
          </cols>
          <sheetData>
        \(rowsXML)
          </sheetData>
        </worksheet>
        """
    }

    private enum XLSXCell {
        case inlineString(col: Int, value: String, style: Int)
        case number(col: Int, value: Double, style: Int)
    }

    private static func xmlRow(index: Int, cells: [XLSXCell]) -> String {
        let cellXML = cells.map { cell -> String in
            switch cell {
            case .inlineString(let col, let value, let style):
                let ref = "\(columnLetter(col))\(index)"
                return "<c r=\"\(ref)\" t=\"inlineStr\" s=\"\(style)\"><is><t>\(xmlEscape(value))</t></is></c>"
            case .number(let col, let value, let style):
                let ref = "\(columnLetter(col))\(index)"
                return "<c r=\"\(ref)\" t=\"n\" s=\"\(style)\"><v>\(String(format: "%.2f", value))</v></c>"
            }
        }.joined()
        return "<row r=\"\(index)\">\(cellXML)</row>\n"
    }

    private static func columnLetter(_ column: Int) -> String {
        var col = column
        var result = ""
        while col > 0 {
            let rem = (col - 1) % 26
            if let scalar = UnicodeScalar(65 + rem) {
                result = String(Character(scalar)) + result
            }
            col = (col - 1) / 26
        }
        return result
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned)
    }

    private static func makeAliasMap(aliases: [AccountAliasSnapshot]) -> [String: AccountAliasSnapshot] {
        Dictionary(
            aliases.map { (AccountKeyNormalizer.normalize($0.accountKey).uppercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private static let contentTypesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      <Default Extension="xml" ContentType="application/xml"/>
      <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
      <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
      <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
      <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
    </Types>
    """

    private static let rootRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
      <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static let workbookXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
      <sheets>
        <sheet name="Transactions" sheetId="1" r:id="rId1"/>
        <sheet name="Category Summary" sheetId="2" r:id="rId2"/>
      </sheets>
    </workbook>
    """

    private static let workbookRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
      <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
      <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>
      <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
    </Relationships>
    """

    private static let stylesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
      <numFmts count="1">
        <numFmt numFmtId="164" formatCode="#,##0.00"/>
      </numFmts>
      <fonts count="2">
        <font><sz val="11"/><name val="Calibri"/></font>
        <font><b/><sz val="11"/><name val="Calibri"/></font>
      </fonts>
      <fills count="2">
        <fill><patternFill patternType="none"/></fill>
        <fill><patternFill patternType="gray125"/></fill>
      </fills>
      <borders count="1">
        <border><left/><right/><top/><bottom/><diagonal/></border>
      </borders>
      <cellStyleXfs count="1">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
      </cellStyleXfs>
      <cellXfs count="3">
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
        <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
        <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
      </cellXfs>
    </styleSheet>
    """
}

nonisolated enum StoredZipBuilder {
    static func buildArchive(entries: [(path: String, data: Data)]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let payload = entry.data
            let crc = crc32(payload)
            let localOffset = UInt32(archive.count)

            // Local File Header
            archive.appendUInt32(0x04034B50)
            archive.appendUInt16(20) // version needed
            archive.appendUInt16(0)  // flags
            archive.appendUInt16(0)  // method = stored
            archive.appendUInt16(0)  // mod time
            archive.appendUInt16(0x5421) // mod date
            archive.appendUInt32(crc)
            archive.appendUInt32(UInt32(payload.count))
            archive.appendUInt32(UInt32(payload.count))
            archive.appendUInt16(UInt16(nameData.count))
            archive.appendUInt16(0) // extra len
            archive.append(nameData)
            archive.append(payload)

            // Central Directory Header
            centralDirectory.appendUInt32(0x02014B50)
            centralDirectory.appendUInt16(20) // version made by
            centralDirectory.appendUInt16(20) // version needed
            centralDirectory.appendUInt16(0)  // flags
            centralDirectory.appendUInt16(0)  // method = stored
            centralDirectory.appendUInt16(0)  // mod time
            centralDirectory.appendUInt16(0x5421) // mod date
            centralDirectory.appendUInt32(crc)
            centralDirectory.appendUInt32(UInt32(payload.count))
            centralDirectory.appendUInt32(UInt32(payload.count))
            centralDirectory.appendUInt16(UInt16(nameData.count))
            centralDirectory.appendUInt16(0) // extra len
            centralDirectory.appendUInt16(0) // comment len
            centralDirectory.appendUInt16(0) // disk number
            centralDirectory.appendUInt16(0) // internal attrs
            centralDirectory.appendUInt32(0) // external attrs
            centralDirectory.appendUInt32(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of Central Directory Record
        archive.appendUInt32(0x06054B50)
        archive.appendUInt16(0) // disk number
        archive.appendUInt16(0) // start disk
        archive.appendUInt16(UInt16(entries.count))
        archive.appendUInt16(UInt16(entries.count))
        archive.appendUInt32(cdSize)
        archive.appendUInt32(cdOffset)
        archive.appendUInt16(0) // comment len

        return archive
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask = UInt32(bitPattern: -Int32(crc & 1))
                crc = (crc >> 1) ^ (0xEDB88320 & mask)
            }
        }
        return ~crc
    }
}

private extension Data {
    nonisolated mutating func appendUInt16(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    nonisolated mutating func appendUInt32(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
