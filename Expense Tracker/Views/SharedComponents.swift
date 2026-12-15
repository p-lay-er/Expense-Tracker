import SwiftData
import SwiftUI

struct CategoryIconBadge: View {
    let category: ExpenseCategory?
    let fallbackName: String
    var size: CGFloat = 38

    var body: some View {
        let color = category?.color ?? Color(hex: "#64748B")
        let symbol = category?.sfSymbol ?? "indianrupeesign.circle.fill"

        ZStack {
            Circle()
                .fill(color.opacity(0.16))
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(category?.name ?? fallbackName)
    }
}

struct ExpenseRowView: View {
    let expense: Expense
    let category: ExpenseCategory?
    var accountDisplayName: String? = nil

    private var accountLabelText: String {
        if let accountDisplayName, !accountDisplayName.isEmpty {
            return accountDisplayName
        }
        return AccountKeyNormalizer.normalize(expense.accountHint)
    }

    var body: some View {
        HStack(spacing: 12) {
            CategoryIconBadge(category: category, fallbackName: expense.categoryName)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(expense.merchant)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)

                    if expense.isPendingApproval {
                        Text("Review")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    } else if expense.isInternalTransfer {
                        Text("Transfer")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.16), in: Capsule())
                            .foregroundStyle(.blue)
                    } else if expense.matchedRuleID != nil {
                        Image(systemName: "wand.and.stars")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if expense.source == .ocrScreenshot {
                        Image(systemName: "doc.viewfinder")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if expense.source == .shareExtension {
                        Image(systemName: "square.and.arrow.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    Text(expense.categoryName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text("•")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    Label(expense.paymentMethod.displayName, systemImage: expense.paymentMethod.sfSymbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleOnly)

                    if !accountLabelText.isEmpty {
                        Text(accountLabelText)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(INRFormatter.formatSigned(expense.amount, kind: expense.transactionKind))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(amountColor)

                Text(expense.date, format: .dateTime.hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private var amountColor: Color {
        switch expense.transactionKind {
        case .expense:
            return .primary
        case .refund, .income:
            return .green
        case .internalTransfer:
            return .secondary
        }
    }
}

struct ConfidenceBadge: View {
    let confidence: ParseConfidence

    var body: some View {
        Label(confidence.displayName, systemImage: symbolName)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tintColor.opacity(0.16), in: Capsule())
            .foregroundStyle(tintColor)
    }

    private var tintColor: Color {
        switch confidence {
        case .high: return .green
        case .medium: return .blue
        case .low: return .orange
        }
    }

    private var symbolName: String {
        switch confidence {
        case .high: return "checkmark.seal.fill"
        case .medium: return "sparkles"
        case .low: return "exclamationmark.triangle.fill"
        }
    }
}
