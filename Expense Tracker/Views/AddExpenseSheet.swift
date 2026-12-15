import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct AddExpenseSheet: View {
    enum EntryMode: String, CaseIterable, Identifiable {
        case pasteMessage = "Paste SMS"
        case scanReceipt = "Scan Receipt"
        case manual = "Manual"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @State private var mode: EntryMode

    // Paste SMS fields
    @State private var smsText = ""
    @State private var smsSender = ""
    @State private var isAnalyzing = false
    @State private var ingestionReport: IngestionOutcomeReport?

    // Scan Receipt (OCR) fields
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var selectedReceiptImage: UIImage?
    @State private var showingCameraPicker = false
    @State private var isScanningReceipt = false
    @State private var ocrErrorMessage: String?
    @State private var hasScannedDraft = false
    @State private var ocrRawText = ""
    @State private var ocrConfidence: ParseConfidence = .medium
    @State private var ocrConfidenceReason = ""
    @State private var ocrAmountText = ""
    @State private var ocrMerchant = ""
    @State private var ocrRawMerchant = ""
    @State private var ocrUpiVpa = ""
    @State private var ocrCategoryName = ExpenseCategory.defaultSeeds.first?.name ?? ExpenseCategory.fallbackCategoryName
    @State private var ocrTransactionKind: TransactionKind = .expense
    @State private var ocrPaymentMethod: PaymentMethod = .upi
    @State private var ocrAccountHint = ""
    @State private var ocrDate = Date()
    @State private var ocrNotes = ""

    // Manual fields
    @State private var amountText = ""
    @State private var merchant = ""
    @State private var categoryName = ExpenseCategory.defaultSeeds.first?.name ?? ExpenseCategory.fallbackCategoryName
    @State private var transactionKind: TransactionKind = .expense
    @State private var paymentMethod: PaymentMethod = .upi
    @State private var accountHint = ""
    @State private var date = Date()
    @State private var notes = ""

    init(initialMode: EntryMode = .pasteMessage) {
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Entry Mode", selection: $mode) {
                        ForEach(EntryMode.allCases) { entryMode in
                            Text(entryMode.rawValue).tag(entryMode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                switch mode {
                case .pasteMessage:
                    pasteMessageSection
                case .scanReceipt:
                    scanReceiptSection
                case .manual:
                    manualEntrySection
                }
            }
            .navigationTitle("Add Expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }

                if mode == .manual {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { saveManualExpense() }
                            .disabled(!canSaveManual)
                    }
                } else if mode == .scanReceipt && hasScannedDraft {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { saveScannedExpense() }
                            .disabled(!canSaveScanned)
                    }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task { await loadAndScanPhotoItem(newItem) }
            }
            .sheet(isPresented: $showingCameraPicker) {
                ReceiptCameraPicker { image in
                    selectedReceiptImage = image
                    Task { await scanReceiptImage(image) }
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: - Paste SMS Section

    @ViewBuilder
    private var pasteMessageSection: some View {
        Section("Incoming Message") {
            TextField("Sender (Optional, e.g. HDFCBK)", text: $smsSender)
                .textInputAutocapitalization(.characters)

            TextField(
                "Paste bank/UPI SMS here (e.g. Rs.450.00 debited from A/c XX4821 for UPI/SWIGGY...)",
                text: $smsText,
                axis: .vertical
            )
            .lineLimit(4...8)
        }

        Section {
            Button {
                Task { await analyzePastedMessage() }
            } label: {
                HStack {
                    if isAnalyzing {
                        ProgressView()
                            .padding(.trailing, 4)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(isAnalyzing ? "Analyzing Locally..." : "Analyze & Add Expense")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(smsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAnalyzing)
        } footer: {
            Text("Runs the exact same 3-tier decision funnel as iPhone Shortcuts: Pre-Filter -> Saved Rules -> Apple Intelligence.")
        }

        if let report = ingestionReport {
            Section("Result") {
                VStack(alignment: .leading, spacing: 8) {
                    Label(report.outcome.rawValue, systemImage: outcomeIcon(report.outcome))
                        .font(.headline)
                        .foregroundStyle(outcomeColor(report.outcome))

                    Text(report.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text(report.usedAppleIntelligence ? "Processed with Apple Intelligence" : "Processed with local deterministic filter/fallback")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)

                if report.outcome == .loggedApproved || report.outcome == .queuedForApproval {
                    Button("Done") { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Scan Receipt (OCR) Section

    @ViewBuilder
    private var scanReceiptSection: some View {
        Section {
            if let selectedReceiptImage {
                HStack(spacing: 12) {
                    Image(uiImage: selectedReceiptImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 68, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(isScanningReceipt ? "Reading Receipt On-Device..." : "Scanned with Apple Vision")
                            .font(.subheadline.weight(.semibold))
                        Text(isScanningReceipt ? "Recognizing text & parsing INR fields locally" : "Review & edit any field below before saving.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if isScanningReceipt {
                        ProgressView()
                    }
                }
                .padding(.vertical, 4)
            }

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Label(
                    selectedReceiptImage == nil ? "Choose Receipt or UPI Screenshot" : "Choose Different Photo",
                    systemImage: "photo.on.rectangle.angled"
                )
            }

            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showingCameraPicker = true
                } label: {
                    Label("Take Photo with Camera", systemImage: "camera.viewfinder")
                }
            }
        } header: {
            Text("On-Device Receipt & Screenshot OCR")
        } footer: {
            Text("Uses Apple Vision text recognition and Apple Intelligence completely offline. No image ever leaves your iPhone.")
        }

        if let ocrErrorMessage {
            Section {
                Label(ocrErrorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }

        if hasScannedDraft {
            Section("Review Extracted Details") {
                HStack {
                    Text("₹")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Amount in INR", text: $ocrAmountText)
                        .keyboardType(.decimalPad)
                        .font(.title3.weight(.semibold).monospacedDigit())
                }

                TextField("Merchant or Payee", text: $ocrMerchant)

                Picker("Category", selection: $ocrCategoryName) {
                    ForEach(categories) { category in
                        Label(category.name, systemImage: category.sfSymbol)
                            .tag(category.name)
                    }
                }

                Picker("Type", selection: $ocrTransactionKind) {
                    ForEach(TransactionKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }

                Picker("Payment Method", selection: $ocrPaymentMethod) {
                    ForEach(PaymentMethod.allCases) { method in
                        Text(method.displayName).tag(method)
                    }
                }

                TextField("Card / Account (Optional, e.g. XX1359)", text: $ocrAccountHint)
                DatePicker("Date", selection: $ocrDate)
                TextField("Notes (Optional)", text: $ocrNotes, axis: .vertical)
                    .lineLimit(2...4)
            }

            if !ocrRawText.isEmpty {
                Section("Recognized Text") {
                    Text(ocrRawText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section {
                Button {
                    saveScannedExpense()
                } label: {
                    Label("Save Scanned Expense", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSaveScanned)
            }
        }
    }

    // MARK: - Manual Entry Section

    @ViewBuilder
    private var manualEntrySection: some View {
        Section("INR Details") {
            HStack {
                Text("₹")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Amount in INR", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.title3.weight(.semibold).monospacedDigit())
            }

            TextField("Merchant or Payee", text: $merchant)

            Picker("Category", selection: $categoryName) {
                ForEach(categories) { category in
                    Label(category.name, systemImage: category.sfSymbol)
                        .tag(category.name)
                }
            }

            Picker("Type", selection: $transactionKind) {
                ForEach(TransactionKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }

            Picker("Payment Method", selection: $paymentMethod) {
                ForEach(PaymentMethod.allCases) { method in
                    Text(method.displayName).tag(method)
                }
            }

            TextField("Card / Account (Optional, e.g. XX1359)", text: $accountHint)

            DatePicker("Date", selection: $date)
            TextField("Notes (Optional)", text: $notes, axis: .vertical)
                .lineLimit(2...4)
        }
    }

    // MARK: - Actions & Validation

    private var canSaveManual: Bool {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return false }
        return !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSaveScanned: Bool {
        let cleaned = ocrAmountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return false }
        return !ocrMerchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func analyzePastedMessage() async {
        isAnalyzing = true
        let report = await MessageIngestionCoordinator.ingest(
            message: smsText,
            sender: smsSender,
            source: .pastedMessage,
            date: Date(),
            in: modelContext,
            recordStats: false
        )
        ingestionReport = report
        isAnalyzing = false
    }

    private func loadAndScanPhotoItem(_ item: PhotosPickerItem) async {
        ocrErrorMessage = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                ocrErrorMessage = "Could not load selected image."
                return
            }
            selectedReceiptImage = image
            await scanReceiptImage(image)
        } catch {
            ocrErrorMessage = "Failed to load photo: \(error.localizedDescription)"
        }
    }

    private func scanReceiptImage(_ image: UIImage) async {
        isScanningReceipt = true
        ocrErrorMessage = nil

        do {
            let draft = try await ReceiptOCRService.parseReceiptImage(image, in: modelContext)
            ocrRawText = draft.recognizedText
            ocrConfidence = (draft.amount ?? 0) > 0 ? .high : .low
            ocrConfidenceReason = draft.usedAppleIntelligence
                ? "Scanned locally with Apple Vision + Apple Intelligence"
                : "Scanned locally with Apple Vision OCR"

            if let parsedAmount = draft.amount, parsedAmount > 0 {
                ocrAmountText = String(format: "%.2f", parsedAmount).replacingOccurrences(of: ".00", with: "")
            } else {
                ocrAmountText = ""
                ocrErrorMessage = "Amount wasn't clearly recognized — please enter it below."
            }

            ocrMerchant = draft.merchant
            ocrRawMerchant = draft.rawMerchant
            ocrUpiVpa = draft.upiVpa
            ocrCategoryName = draft.categoryName
            ocrTransactionKind = draft.transactionKind
            ocrPaymentMethod = draft.paymentMethod
            ocrAccountHint = draft.accountHint
            ocrDate = draft.date
            ocrNotes = draft.notes
            hasScannedDraft = true
        } catch {
            ocrErrorMessage = error.localizedDescription
        }
        isScanningReceipt = false
    }

    private func saveScannedExpense() {
        let cleaned = ocrAmountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(cleaned), amount > 0 else { return }

        let expense = Expense(
            amount: amount,
            merchant: ocrMerchant.trimmingCharacters(in: .whitespacesAndNewlines),
            rawMerchant: ocrRawMerchant,
            upiVpa: ocrUpiVpa,
            date: ocrDate,
            transactionKind: ocrTransactionKind,
            paymentMethod: ocrPaymentMethod,
            accountHint: AccountKeyNormalizer.normalize(ocrAccountHint),
            categoryName: ocrCategoryName,
            rawMessage: ocrRawText,
            sender: "Receipt OCR",
            confidence: ocrConfidence,
            confidenceReason: ocrConfidenceReason,
            approvalStatus: .approved,
            source: .ocrScreenshot,
            notes: ocrNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(expense)
        MessageIngestionCoordinator.reconcileLinks(for: expense, in: modelContext)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }

    private func saveManualExpense() {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(cleaned), amount > 0 else { return }

        let expense = Expense(
            amount: amount,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            transactionKind: transactionKind,
            paymentMethod: paymentMethod,
            accountHint: AccountKeyNormalizer.normalize(accountHint),
            categoryName: categoryName,
            confidence: .high,
            confidenceReason: "Entered manually",
            approvalStatus: .approved,
            source: .manual,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(expense)
        MessageIngestionCoordinator.reconcileLinks(for: expense, in: modelContext)
        try? modelContext.save()
        WidgetSnapshotStore.refresh(from: modelContext)
        dismiss()
    }

    private func outcomeIcon(_ outcome: AutomationOutcome) -> String {
        switch outcome {
        case .loggedApproved: return "checkmark.circle.fill"
        case .queuedForApproval: return "exclamationmark.triangle.fill"
        case .ignoredNonTransaction, .ignoredByRule: return "nosign"
        case .skippedDuplicate: return "doc.on.doc.fill"
        }
    }

    private func outcomeColor(_ outcome: AutomationOutcome) -> Color {
        switch outcome {
        case .loggedApproved: return .green
        case .queuedForApproval: return .orange
        case .ignoredNonTransaction, .ignoredByRule: return .secondary
        case .skippedDuplicate: return .blue
        }
    }
}

private struct ReceiptCameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onImagePicked: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: ReceiptCameraPicker

        init(parent: ReceiptCameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImagePicked(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
