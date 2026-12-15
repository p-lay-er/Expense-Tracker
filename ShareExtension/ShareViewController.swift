import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

private struct SharePendingIntakePayload: Codable {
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

@MainActor
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let rootView = ShareIntakeSheetView(
            loadContent: { [weak self] in
                await self?.extractSharedPayload() ?? .empty
            },
            onSave: { [weak self] payload in
                let saved = Self.enqueuePendingIntake(payload)
                if saved {
                    self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
                }
                return saved
            },
            onCancel: { [weak self] in
                let err = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
                self?.extensionContext?.cancelRequest(withError: err)
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func extractSharedPayload() async -> ExtractedShareDraft {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            return .empty
        }

        for item in items {
            let attachments = item.attachments ?? []
            for provider in attachments {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
                   let image = await loadImage(from: provider) {
                    let ocrText = (try? await recognizeText(from: image)) ?? ""
                    return Self.parseDraft(
                        from: ocrText,
                        previewImage: image,
                        sourceLabel: "Payment Screenshot"
                    )
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await loadText(from: provider, typeIdentifier: UTType.plainText.identifier) {
                    return Self.parseDraft(
                        from: text,
                        previewImage: nil,
                        sourceLabel: "Shared Text"
                    )
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.text.identifier),
                   let text = await loadText(from: provider, typeIdentifier: UTType.text.identifier) {
                    return Self.parseDraft(
                        from: text,
                        previewImage: nil,
                        sourceLabel: "Shared Text"
                    )
                }
            }
        }

        return .empty
    }

    private func loadImage(from provider: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                if let image = item as? UIImage {
                    continuation.resume(returning: image)
                } else if let url = item as? URL,
                          let data = try? Data(contentsOf: url),
                          let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else if let data = item as? Data,
                          let image = UIImage(data: data) {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider, typeIdentifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let str = item as? String {
                    continuation.resume(returning: str)
                } else if let attr = item as? NSAttributedString {
                    continuation.resume(returning: attr.string)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: str)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func recognizeText(from image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { return "" }
        let orientation = Self.cgOrientation(for: image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-IN", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            try handler.perform([request])
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
    }

    private static func cgOrientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private static func enqueuePendingIntake(_ payload: SharePendingIntakePayload) -> Bool {
        guard let groupRoot = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.laypatel.expense-tracker"
        ) else {
            return false
        }
        let dir = groupRoot.appendingPathComponent("pending-share-intakes", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let fileURL = dir.appendingPathComponent("\(payload.id.uuidString).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    private static func parseDraft(
        from rawText: String,
        previewImage: UIImage?,
        sourceLabel: String
    ) -> ExtractedShareDraft {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = extractAmount(from: trimmed)
        let merchant = extractMerchant(from: trimmed)
        let category = guessCategory(from: trimmed, merchant: merchant)
        return ExtractedShareDraft(
            rawText: trimmed,
            amountText: amount.map { String(format: "%.2f", $0).replacingOccurrences(of: ".00", with: "") } ?? "",
            merchant: merchant,
            categoryName: category,
            notes: "",
            sourceLabel: sourceLabel,
            previewImage: previewImage
        )
    }

    private static func extractAmount(from text: String) -> Double? {
        let patterns = [
            #"(?:₹|rs\.?|inr)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#,
            #"([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                if let match = regex.firstMatch(in: text, range: range),
                   match.numberOfRanges > 1,
                   let valueRange = Range(match.range(at: 1), in: text) {
                    let cleaned = text[valueRange].replacingOccurrences(of: ",", with: "")
                    if let val = Double(cleaned), val > 0 {
                        return val
                    }
                }
            }
        }
        for line in text.components(separatedBy: .newlines) {
            let cleaned = line.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let val = Double(cleaned), val > 0, val < 1_000_000 {
                return val
            }
        }
        return nil
    }

    private static func extractMerchant(from text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for (idx, line) in lines.enumerated() {
            let lower = line.lowercased()
            if lower.hasPrefix("paid to ") || lower.hasPrefix("to ") {
                return line
                    .replacingOccurrences(of: "Paid to ", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "To ", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if (lower == "paid to" || lower == "paid successfully to"), idx + 1 < lines.count {
                return lines[idx + 1]
            }
        }
        if let vpaMatch = text.range(of: #"[A-Za-z0-9.\-_]+@[A-Za-z0-9]+"#, options: .regularExpression) {
            return String(text[vpaMatch])
        }
        return lines.first(where: { $0.count >= 3 && $0.rangeOfCharacter(from: .letters) != nil }) ?? "Shared Expense"
    }

    private static func guessCategory(from text: String, merchant: String) -> String {
        let combined = "\(merchant) \(text)".lowercased()
        let map: [([String], String)] = [
            (["swiggy", "zomato", "cafe", "restaurant", "starbucks", "dominos"], "Food & Dining"),
            (["zepto", "blinkit", "instamart", "bigbasket", "dmart", "grocery"], "Groceries"),
            (["uber", "ola", "rapido", "metro", "petrol", "fuel", "fastag"], "Transport & Fuel"),
            (["airtel", "jio", "electricity", "recharge", "bill"], "Bills & Recharge"),
            (["amazon", "flipkart", "myntra", "nykaa"], "Shopping"),
            (["apollo", "pharmeasy", "1mg", "pharmacy", "hospital"], "Health & Pharmacy")
        ]
        for (keys, cat) in map where keys.contains(where: { combined.contains($0) }) {
            return cat
        }
        return "Other"
    }
}

private struct ExtractedShareDraft {
    var rawText: String
    var amountText: String
    var merchant: String
    var categoryName: String
    var notes: String
    var sourceLabel: String
    var previewImage: UIImage?

    static let empty = ExtractedShareDraft(
        rawText: "",
        amountText: "",
        merchant: "",
        categoryName: "Other",
        notes: "",
        sourceLabel: "Share Sheet",
        previewImage: nil
    )
}

private struct ShareIntakeSheetView: View {
    let loadContent: () async -> ExtractedShareDraft
    let onSave: (SharePendingIntakePayload) -> Bool
    let onCancel: () -> Void

    @State private var draft = ExtractedShareDraft.empty
    @State private var isLoading = true
    @State private var saveFailed = false

    private let categoryOptions = [
        "Food & Dining",
        "Groceries",
        "Transport & Fuel",
        "Bills & Recharge",
        "Shopping",
        "Subscriptions",
        "Health & Pharmacy",
        "Entertainment",
        "Travel",
        "Other"
    ]

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Scanning on-device with Vision OCR…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if let image = draft.previewImage {
                        Section {
                            HStack {
                                Spacer()
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 160)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Spacer()
                            }
                        }
                    }

                    Section("Expense Details") {
                        HStack {
                            Text("₹")
                                .font(.title3.bold())
                            TextField("Amount", text: $draft.amountText)
                                .keyboardType(.decimalPad)
                        }

                        TextField("Merchant / Payee", text: $draft.merchant)

                        Picker("Category", selection: $draft.categoryName) {
                            ForEach(categoryOptions, id: \.self) { cat in
                                Text(cat).tag(cat)
                            }
                        }

                        TextField("Notes (optional)", text: $draft.notes)
                    }

                    if !draft.rawText.isEmpty {
                        Section("Detected Text (On-Device)") {
                            Text(draft.rawText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(6)
                        }
                    }

                    if saveFailed {
                        Section {
                            Text("Could not access the shared App Group container.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle("Log to Expense Tracker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let parsedAmount = Double(
                            draft.amountText
                                .replacingOccurrences(of: ",", with: "")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        let payload = SharePendingIntakePayload(
                            id: UUID(),
                            text: draft.rawText.isEmpty ? "Paid ₹\(draft.amountText) to \(draft.merchant)" : draft.rawText,
                            sender: draft.sourceLabel,
                            sourceLabel: draft.sourceLabel,
                            createdAt: Date(),
                            overrideAmount: parsedAmount,
                            overrideMerchant: draft.merchant,
                            overrideCategory: draft.categoryName,
                            notes: draft.notes
                        )
                        if !onSave(payload) {
                            saveFailed = true
                        }
                    }
                    .disabled(isLoading || ((Double(draft.amountText) ?? 0) <= 0 && draft.rawText.isEmpty))
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            draft = await loadContent()
            isLoading = false
        }
    }
}
