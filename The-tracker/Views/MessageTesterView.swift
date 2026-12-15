import SwiftData
import SwiftUI

struct MessageTesterView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ExpenseCategory.sortOrder) private var categories: [ExpenseCategory]

    @State private var sender = "HDFCBK"
    @State private var messageText = "Amt Sent Rs.485.00 From HDFC Bank A/C *4821 To SWIGGY ON 12-12-26 Ref 634712890123"
    @State private var isTesting = false
    @State private var previewResult: TestPreviewResult?
    @State private var savedOutcome: IngestionOutcomeReport?

    private struct SampleMessage: Identifiable {
        let id = UUID()
        let label: String
        let sender: String
        let body: String
    }

    private struct TestPreviewResult {
        let stageReached: String
        let isTransaction: Bool
        let detail: String
        let amount: Double?
        let merchant: String?
        let category: String?
        let confidence: ParseConfidence?
        let usedAppleIntelligence: Bool
    }

    private let samples: [SampleMessage] = [
        SampleMessage(
            label: "HDFC Zepto",
            sender: "HDFCBK-S",
            body: "Rs.858 spent on HDFC Bank Card x1359 at ZEPTOMA12276812 on 2026-12-12:17:46:03.Not U? To Block & Reissue Call 18002586161/SMS BLOCK CC 1359 to 7308080808"
        ),
        SampleMessage(
            label: "UPI Food",
            sender: "HDFCBK",
            body: "Amt Sent Rs.485.00 From HDFC Bank A/C *4821 To SWIGGY ON 12-12-26 Ref 634712890123"
        ),
        SampleMessage(
            label: "Card Spend",
            sender: "SBICRD",
            body: "Rs.2,399.00 spent on SBI Credit Card XX9014 at AMAZON PAY INDIA on 12Dec26. Avl Lmt Rs.84,210."
        ),
        SampleMessage(
            label: "Ambiguous P2P",
            sender: "ICICIB",
            body: "Dear Customer, Acct XX1122 is debited with INR 1,500.00 on 12-Dec-26; RAHUL SHARMA credited. UPI:634711."
        ),
        SampleMessage(
            label: "IPO Block",
            sender: "HDFCBK",
            body: "Rs.14,960.00 has been blocked in A/c XX4821 for IPO mandate Bajaj Housing Finance UMN991122. Amt will be debited upon allotment."
        ),
        SampleMessage(
            label: "IPO Unblock",
            sender: "HDFCBK",
            body: "Rs.14,960.00 unblocked in A/c XX4821 as IPO mandate UMN991122 was revoked due to no allotment."
        ),
        SampleMessage(
            label: "IPO Allotment",
            sender: "HDFCBK",
            body: "Partial allotment: Rs.7,480.00 debited from blocked amt in A/c XX4821 for IPO mandate UMN991122. Remaining Rs.7,480.00 unblocked."
        ),
        SampleMessage(
            label: "OTP (Ignore)",
            sender: "AX-HDFCBK",
            body: "194820 is your OTP for transaction of Rs.1,200.00 at Flipkart. Do not share OTP with anyone."
        ),
        SampleMessage(
            label: "Chat (Ignore)",
            sender: "+919876543210",
            body: "Hey bro, send me 500 rs when you get free tonight"
        ),
        SampleMessage(
            label: "Loan Ad (Ignore)",
            sender: "VM-BAJAJF",
            body: "Congratulations! Pre-approved Instant Loan of Rs.5,00,000 available for you. Apply now!"
        )
    ]

    var body: some View {
        Form {
            Section("Quick Sample Messages") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(samples) { sample in
                            Button(sample.label) {
                                sender = sample.sender
                                messageText = sample.body
                                previewResult = nil
                                savedOutcome = nil
                            }
                            .font(.caption.weight(.medium))
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Message Input") {
                TextField("Sender (e.g. HDFCBK or +91...)", text: $sender)
                    .textInputAutocapitalization(.characters)

                TextField("Message text", text: $messageText, axis: .vertical)
                    .lineLimit(4...8)
            }

            Section {
                Button {
                    Task { await runDryCheck() }
                } label: {
                    HStack {
                        if isTesting {
                            ProgressView().padding(.trailing, 4)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                        }
                        Text("Simulate Decision Funnel (Dry Run)")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)

                Button {
                    Task { await runAndSave() }
                } label: {
                    Label("Run & Save If Valid Transaction", systemImage: "tray.and.arrow.down.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTesting)
            }

            if let previewResult {
                Section("Dry Run Output") {
                    LabeledContent("Stage", value: previewResult.stageReached)
                    LabeledContent("Valid Transaction", value: previewResult.isTransaction ? "Yes" : "No (Discarded)")
                    if let amount = previewResult.amount, previewResult.isTransaction {
                        LabeledContent("Amount", value: INRFormatter.format(amount))
                    }
                    if let merchant = previewResult.merchant, !merchant.isEmpty {
                        LabeledContent("Merchant", value: merchant)
                    }
                    if let category = previewResult.category, !category.isEmpty {
                        LabeledContent("Category", value: category)
                    }
                    if let confidence = previewResult.confidence {
                        LabeledContent("Confidence", value: confidence.displayName)
                    }
                    LabeledContent("Engine", value: previewResult.usedAppleIntelligence ? "Apple Intelligence" : "Local Filter / Fallback")

                    Text(previewResult.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let savedOutcome {
                Section("Saved Result") {
                    LabeledContent("Outcome", value: savedOutcome.outcome.rawValue)
                    Text(savedOutcome.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Test Message Parser")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runDryCheck() async {
        isTesting = true
        savedOutcome = nil
        let trimmedMsg = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)

        if let ignoreRule = RuleEngine.findMatchingRule(
            message: trimmedMsg,
            sender: trimmedSender,
            merchant: nil,
            in: modelContext
        ), ignoreRule.action == .ignore {
            previewResult = TestPreviewResult(
                stageReached: "1. Saved Ignore Rule",
                isTransaction: false,
                detail: "Matched ignore rule '\(ignoreRule.name)'.",
                amount: nil,
                merchant: nil,
                category: nil,
                confidence: nil,
                usedAppleIntelligence: false
            )
            isTesting = false
            return
        }

        if case .reject(let reason) = MessagePreFilter.evaluate(message: trimmedMsg) {
            previewResult = TestPreviewResult(
                stageReached: "1. Instant Pre-Filter",
                isTransaction: false,
                detail: reason,
                amount: nil,
                merchant: nil,
                category: nil,
                confidence: nil,
                usedAppleIntelligence: false
            )
            isTesting = false
            return
        }

        let categoryNames = categories.map(\.name)
        let parsed = await ExpenseParserService.parseMessage(
            trimmedMsg,
            sender: trimmedSender,
            availableCategories: categoryNames
        )

        if !parsed.isValidTransaction {
            previewResult = TestPreviewResult(
                stageReached: "2. AI Transaction Triage",
                isTransaction: false,
                detail: parsed.validityReason,
                amount: nil,
                merchant: nil,
                category: nil,
                confidence: nil,
                usedAppleIntelligence: parsed.usedAppleIntelligence
            )
            isTesting = false
            return
        }

        let matchedRule = RuleEngine.findMatchingRule(
            message: trimmedMsg,
            sender: trimmedSender,
            merchant: parsed.merchant,
            in: modelContext
        )

        let finalCategory = matchedRule?.action == .categorize ? matchedRule?.targetCategoryName : parsed.categoryName
        let finalConfidence: ParseConfidence = matchedRule != nil ? .high : parsed.confidence
        let stageNote: String
        switch parsed.mandateAction {
        case .block:
            stageNote = "2. Money Block (IPO / Mandate Hold)"
        case .unblock:
            stageNote = "2. Money Unblocked (Released)"
        case .allotmentDeduction:
            stageNote = "2. IPO Allotment Deduction (Expense)"
        case .none:
            stageNote = matchedRule != nil
                ? "3. Matched Rule '\(matchedRule?.name ?? "")' (Auto-Approved)"
                : (finalConfidence == .low ? "3. Queued in Needs Approval (Low Confidence)" : "3. Auto-Approved")
        }

        let categoryDisplay: String? = (parsed.mandateAction == .block || parsed.mandateAction == .unblock)
            ? (parsed.accountHint.isEmpty ? "Mandate Hold" : "Account \(parsed.accountHint)")
            : finalCategory

        previewResult = TestPreviewResult(
            stageReached: stageNote,
            isTransaction: true,
            detail: parsed.confidenceReason.isEmpty ? parsed.validityReason : parsed.confidenceReason,
            amount: parsed.amount,
            merchant: matchedRule?.normalizedMerchant.isEmpty == false ? matchedRule?.normalizedMerchant : parsed.merchant,
            category: categoryDisplay,
            confidence: finalConfidence,
            usedAppleIntelligence: parsed.usedAppleIntelligence
        )
        isTesting = false
    }

    private func runAndSave() async {
        isTesting = true
        previewResult = nil
        savedOutcome = await MessageIngestionCoordinator.ingest(
            message: messageText,
            sender: sender,
            source: .pastedMessage,
            date: Date(),
            in: modelContext,
            recordStats: true
        )
        isTesting = false
    }
}
