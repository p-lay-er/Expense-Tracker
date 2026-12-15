import SwiftData
import SwiftUI

struct ExportDataSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query private var aliases: [AccountAlias]

    var initialMonth: Date = Date()

    @State private var format: ExportFormat = .xlsx
    @State private var scopeMode: ExportScopeMode = .currentMonth
    @State private var selectedMonth: Date
    @State private var customStartDate: Date
    @State private var customEndDate: Date = Date()
    @State private var includePending = false
    @State private var includeInternalTransfers = false
    @State private var exportedFileURL: URL?
    @State private var errorMessage: String?

    init(initialMonth: Date = Date()) {
        self.initialMonth = initialMonth
        _selectedMonth = State(initialValue: initialMonth)
        let cal = Calendar.current
        let monthStart = cal.dateInterval(of: .month, for: initialMonth)?.start ?? initialMonth
        _customStartDate = State(initialValue: monthStart)
    }

    private var activeRange: (start: Date, end: Date, label: String) {
        let cal = Calendar.current
        switch scopeMode {
        case .currentMonth:
            let now = Date()
            let interval = cal.dateInterval(of: .month, for: now)
            let start = interval?.start ?? now
            let end = cal.date(byAdding: .day, value: -1, to: interval?.end ?? now) ?? now
            return (start, end, now.formatted(.dateTime.month(.abbreviated).year()))
        case .specificMonth:
            let interval = cal.dateInterval(of: .month, for: selectedMonth)
            let start = interval?.start ?? selectedMonth
            let end = cal.date(byAdding: .day, value: -1, to: interval?.end ?? selectedMonth) ?? selectedMonth
            return (start, end, selectedMonth.formatted(.dateTime.month(.abbreviated).year()))
        case .customRange:
            return (min(customStartDate, customEndDate), max(customStartDate, customEndDate), "Custom_Range")
        }
    }

    private var currentConfig: ExportFilterConfig {
        let range = activeRange
        return ExportFilterConfig(
            startDate: range.start,
            endDate: range.end,
            includePending: includePending,
            includeInternalTransfers: includeInternalTransfers,
            format: format,
            fileLabel: "Expense_Tracker_\(range.label.replacingOccurrences(of: " ", with: "_"))"
        )
    }

    private var recordSnapshots: [ExpenseSnapshotRecord] {
        SpendingQueryService.snapshots(from: expenses)
    }

    private var aliasSnapshots: [AccountAliasSnapshot] {
        SpendingQueryService.aliasSnapshots(from: aliases)
    }

    private var previewFiltered: [ExpenseSnapshotRecord] {
        ExpenseExporterService.filterRecords(records: recordSnapshots, config: currentConfig)
    }

    private var previewNetSpend: Decimal {
        SpendingMath.netSpend(
            in: previewFiltered.filter { !$0.isPendingApproval },
            from: Date.distantPast,
            toExclusive: Date.distantFuture
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Export Format") {
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: format) { _, _ in
                        exportedFileURL = nil
                    }
                }

                Section("Date Scope") {
                    Picker("Range", selection: $scopeMode) {
                        ForEach(ExportScopeMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .onChange(of: scopeMode) { _, _ in
                        exportedFileURL = nil
                    }

                    if scopeMode == .specificMonth {
                        HStack {
                            Button {
                                if let prev = Calendar.current.date(byAdding: .month, value: -1, to: selectedMonth) {
                                    selectedMonth = prev
                                    exportedFileURL = nil
                                }
                            } label: {
                                Image(systemName: "chevron.left.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)

                            Spacer()
                            Text(selectedMonth, format: .dateTime.month(.wide).year())
                                .font(.subheadline.weight(.semibold))
                            Spacer()

                            Button {
                                if let next = Calendar.current.date(byAdding: .month, value: 1, to: selectedMonth) {
                                    selectedMonth = next
                                    exportedFileURL = nil
                                }
                            } label: {
                                Image(systemName: "chevron.right.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                        }
                    } else if scopeMode == .customRange {
                        DatePicker("From", selection: $customStartDate, displayedComponents: .date)
                            .onChange(of: customStartDate) { _, _ in exportedFileURL = nil }
                        DatePicker("To", selection: $customEndDate, displayedComponents: .date)
                            .onChange(of: customEndDate) { _, _ in exportedFileURL = nil }
                    }
                }

                Section("Filters") {
                    Toggle("Include Pending Approval", isOn: $includePending)
                        .onChange(of: includePending) { _, _ in exportedFileURL = nil }
                    Toggle("Include Internal Transfers", isOn: $includeInternalTransfers)
                        .onChange(of: includeInternalTransfers) { _, _ in exportedFileURL = nil }
                }

                Section("Preview") {
                    LabeledContent("Matching Transactions", value: "\(previewFiltered.count)")
                    LabeledContent("Net Approved Spend", value: INRFormatter.formatDecimal(previewNetSpend))
                    if format == .xlsx {
                        Text("Includes 2 worksheets: Transactions & Category Summary.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("UTF-8 CSV with Excel BOM header.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if let exportedFileURL {
                        ShareLink(item: exportedFileURL) {
                            Label("Share \(format.displayName)", systemImage: "square.and.arrow.up")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button {
                            generateExport()
                        } label: {
                            Label("Prepare \(format.displayName)", systemImage: "doc.badge.arrow.up")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(previewFiltered.isEmpty)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Export Data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func generateExport() {
        errorMessage = nil
        do {
            exportedFileURL = try ExpenseExporterService.generateExportFile(
                records: recordSnapshots,
                aliases: aliasSnapshots,
                config: currentConfig
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
