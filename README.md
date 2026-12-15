# Lay's Expense Tracker (`Lay's ET`)

A privacy-first, **100% on-device** iOS personal finance and INR expense tracker built with SwiftUI, SwiftData, Apple Intelligence (`FoundationModels`), Vision OCR, App Intents, WidgetKit, and an iOS Share Extension.

Designed specifically around Indian banking SMS alerts, RuPay-on-UPI, UPI VPAs, credit card billing cycles, and Indian payment apps (GPay, PhonePe, Paytm, CRED, BHIM) — with zero third-party dependencies and zero cloud data transmission.

---

## Key Features

### 1. Automated SMS & Payment Alert Ingestion (3-Tier Funnel)
`MessageIngestionCoordinator` processes incoming bank/UPI alerts locally through a deterministic-plus-AI pipeline:
1. **Explicit Ignore Rules (`RuleEngine`)**: Immediately drops messages matching user-defined ignore rules.
2. **Sub-Millisecond Pre-Filter (`MessagePreFilter`)**: Rejects OTPs, promotional/loan offers, and casual messages without invoking the language model unless strong completion cues are present.
3. **On-Device AI + Deterministic Safety Net (`ExpenseParserService`)**:
   - Uses Apple's on-device `FoundationModels` (`SystemLanguageModel.default` with structured `@Generable` output `AIExpenseExtraction`) to classify transaction validity, INR amount, merchant, UPI VPA, category, payment method, masked account/card key, and confidence.
   - Includes a deterministic bank-alert rescue path (`rescueBankAlertIfStrongEvidence`) and full regex/heuristic `fallbackParse` when Apple Intelligence is unavailable.
4. **Merchant, VPA & Rule Resolution (`MerchantAliasResolver`)**:
   - Strips payment gateway prefixes (e.g., `RZP*`, `RAZORPAY*`, `PAYU*`, `CASHFREE*`, `BILLDESK*`) and matches against 42+ seeded Indian merchants (Swiggy, Zomato, Zepto, Blinkit, Amazon, Flipkart, Uber, Ola, IRCTC, Airtel, Jio, etc.) plus custom user aliases.
   - Applies user-defined categorization rules (`MessageRule`).
5. **Smart Deduplication, Transfer Pairing & Refund Linking**:
   - Prevents duplicate logging via 15-minute bucketed `messageHash` checks.
   - Pairs cross-account self-transfers and credit card bill payments (±15 minutes, matching amount, opposite direction) as `internalTransfer` so they are excluded from spend totals.
   - Automatically links refunds, reversals, and cashback credits to original debits within 30 days.

### 2. Receipt & UPI Screenshot OCR (Camera, Photos & Share Extension)
- **In-App Scanning (`ReceiptOCRService`, `AddExpenseSheet`)**: Capture paper receipts with the camera or pick payment screenshots from Photos. Uses `Vision` (`VNRecognizeTextRequest`, `.accurate`, `en-IN`/`en-US`) followed by `FoundationModels` (`AIReceiptExtraction`) or heuristic parsing.
- **iOS Share Extension (`ShareViewController`)**: Share a payment screenshot or message text directly from any app into **Lay's ET**. OCR and parsing run locally inside the extension, presenting a quick review sheet before queueing JSON payloads into the shared App Group container (`ShareIntakeService`).

### 3. Siri & Apple Shortcuts Automation (`ExpenseAppShortcuts`)
Exposes four `AppIntents` via `ExpenseAppShortcuts`:
- **Process Message for Expense (`LogExpenseFromMessageIntent`)**: Connects to an iOS Shortcuts Personal Automation to parse incoming SMS/text messages automatically in the background.
- **Log Expense (`LogExpenseIntent`)**: Quick manual or voice logging of an INR transaction.
- **Get Current Month Spend (`GetCurrentMonthSpendIntent`)**: Returns net INR spend since the 1st of the month with a custom SwiftUI snippet (`CurrentMonthSpendSnippetView`).
- **Ask About Spending (`AskExpenseIntent`)**: Query your spending history using natural language via Siri or Shortcuts.

### 4. On-Device AI Financial Insights & Charts (`InsightsView`, `ExpenseInsightsService`)
- **Ask Apple Intelligence (Local)**: Uses `FoundationModels` tool calling with three local data tools:
  - `fetch_transactions` (`FetchTransactionsTool`)
  - `aggregate_spend` (`AggregateSpendTool`)
  - `budget_and_milestone_status` (`BudgetStatusTool`)
  - Automatically falls back to deterministic summaries (`buildSpendingSummary`) when Apple Intelligence is unavailable.
- **Interactive Analytics**: Built with Swift Charts — Category Donut breakdown, Daily Spend Trend bar chart, Category Budget progress bars, and Top Merchants.

### 5. Cards, Bank Accounts, Billing Cycles & Spend Milestones
- **`AccountAlias` & `AccountKeyNormalizer`**: Groups transactions by normalized card/account keys (e.g., `XX1359`, `XX4821`) or UPI VPA, and infers bank/issuer names (HDFC, ICICI, SBI, Axis, Kotak, Amex, etc.).
- **Custom Nicknames & Statement Cycles (`AccountViews`)**: Name detected cards/accounts, configure custom statement billing cycle start days (`1–28`), and track **Monthly**, **Quarterly**, or **Annual** spend milestones (for credit card fee waivers and reward tiers).

### 6. Needs Approval Queue & Decision Funnel Tester
- **Approval Queue (`ApprovalQueueView`)**: Low-confidence parses are held in `pendingApproval` so they don't skew your monthly totals. Approve with one tap, optionally save a categorization rule (`RuleEngine.suggestDraft`), or mark as *Not a Txn* to delete and auto-create an ignore rule.
- **Message Tester (`MessageTesterView`)**: Dry-run any sample or custom SMS through all funnel stages before saving.

### 7. Home Screen Widgets (`ExpenseWidgetsBundle`)
Powered by `WidgetSnapshotStore` over the shared App Group:
- **Monthly Spend (`MonthlySpendSmallWidget`)**: Current month net INR spend, budget progress bar, and transaction count.
- **Top Categories (`MonthlyCategoriesMediumWidget`)**: Monthly spend alongside the top 4 spending categories.
- **Quick Scan (`ScanReceiptWidget`)**: Lock/Home Screen shortcut deep-linking directly to `laysexpensetracker://scan-receipt`.

### 8. Zero-Dependency CSV & Excel (`.xlsx`) Export (`ExpenseExporterService`)
- Exports filtered transactions (current month, specific month, or custom date range, with toggles for pending items and internal transfers) to:
  - **Excel Workbook (`.xlsx`)**: Pure-Swift OpenXML generator (`StoredZipBuilder`) producing two worksheets — `Transactions` and `Category Summary`.
  - **CSV (`.csv`)**: UTF-8 with Excel BOM header.

---

## Architecture & Project Structure

```text
Expense-Tracker/
├── Expense-Tracker.xcodeproj/
├── MyApp.entitlements                     # App Group: group.com.laypatel.expense-tracker
├── MyApp-Info.plist                       # URL scheme: laysexpensetracker, icons
├── ExpenseWidgetsExtension.entitlements
├── ShareExtension/
│   ├── Info.plist
│   ├── ShareExtension.entitlements
│   └── ShareViewController.swift          # Share sheet UI + Vision OCR + App Group queue writer
├── ExpenseWidgets/
│   ├── Info.plist
│   ├── ExpenseWidgetData.swift            # Shared widget snapshot reader & TimelineProvider
│   ├── ExpenseWidgetsBundle.swift
│   └── ExpenseWidgets.swift               # Small, Medium, and Quick Scan widgets
├── ExpenseTrackerTests/
│   └── ExpenseTrackerTests.swift          # Swift Testing suite (math, cycles, OCR, export, etc.)
└── Expense Tracker/
    ├── MyApp.swift                        # @main entry point & SwiftData ModelContainer
    ├── ContentView.swift                  # 4-tab layout, deep links, share intake drain
    ├── Models/
    │   ├── Expense.swift                  # Core @Model, TransactionKind, PaymentMethod, Confidence
    │   ├── ExpenseCategory.swift          # Categories, SF Symbols, hex colors, 10 default INR seeds
    │   ├── MerchantAlias.swift            # Merchant/VPA normalization + 42 Indian merchant seeds
    │   ├── AccountAlias.swift             # Card/account aliases, billing cycles, milestone targets
    │   └── MessageRule.swift              # Ignore & auto-categorize rules
    ├── Services/
    │   ├── PersistenceController.swift    # App Group SwiftData store, legacy migration, seeding
    │   ├── MessagePreFilter.swift         # Fast pre-filter for OTPs/promos/non-INR texts
    │   ├── ExpenseParserService.swift     # FoundationModels parser + MessageIngestionCoordinator
    │   ├── RuleEngine.swift               # Rule matching, draft generation, retroactive apply
    │   ├── ReceiptOCRService.swift        # Vision text recognition + AI/heuristic receipt parsing
    │   ├── ExpenseInsightsService.swift   # FoundationModels tool-calling Q&A assistant
    │   ├── SpendingQueryService.swift     # Exact Decimal SpendingMath, billing cycles, milestones
    │   ├── ShareIntakeService.swift       # Drains pending-share-intakes JSON files into SwiftData
    │   ├── ExpenseExporterService.swift   # Pure-Swift CSV & two-sheet OpenXML XLSX exporter
    │   ├── WidgetSnapshotStore.swift      # Writes widget-spend-snapshot.json to App Group
    │   └── INRFormatter.swift             # en_IN locale ₹ formatting
    ├── Intents/
    │   ├── ExpenseAppShortcuts.swift      # AppShortcutsProvider registration
    │   ├── LogExpenseFromMessageIntent.swift
    │   ├── LogExpenseIntent.swift
    │   ├── AskExpenseIntent.swift
    │   └── GetCurrentMonthSpendIntent.swift
    └── Views/
        ├── OverviewView.swift
        ├── TransactionsView.swift
        ├── ApprovalQueueView.swift
        ├── InsightsView.swift
        ├── SettingsView.swift
        ├── AddExpenseSheet.swift
        ├── ExpenseDetailSheet.swift
        ├── AccountViews.swift
        ├── CategoriesManagerView.swift
        ├── MerchantAliasesManagerView.swift
        ├── RulesManagerView.swift
        ├── RuleEditorSheet.swift
        ├── MessageTesterView.swift
        ├── ExportDataSheet.swift
        └── SharedComponents.swift
```

---

## Targets & Configuration

| Target | Bundle Identifier | Purpose |
| :--- | :--- | :--- |
| `MyApp` | `com.laypatel.expense-tracker` | Main iOS SwiftUI app (`Lay's ET`) |
| `ExpenseWidgetsExtension` | `com.laypatel.expense-tracker.ExpenseWidgets` | Home Screen / Lock Screen widgets |
| `ShareExtension` | `com.laypatel.expense-tracker.ShareExtension` | Share Sheet image/text intake |
| `ExpenseTrackerTests` | `com.laypatel.expense-tracker.ExpenseTrackerTests` | Unit tests using Swift `Testing` |

### Requirements & Capabilities
- **Platform**: iOS (`IPHONEOS_DEPLOYMENT_TARGET = 27.0`), Swift 5
- **Frameworks**: SwiftUI, SwiftData, Charts, Vision, AppIntents, WidgetKit, PhotosUI, FoundationModels
- **App Group**: `group.com.laypatel.expense-tracker` (must be enabled across `MyApp`, `ExpenseWidgetsExtension`, and `ShareExtension` for shared SwiftData storage, `UserDefaults`, widget snapshots, and Share Extension intake)
- **URL Scheme**: `laysexpensetracker`
  - `laysexpensetracker://scan-receipt` — Opens the receipt scanner
  - `laysexpensetracker://import-share` — Drains pending Share Extension items and switches to Transactions
- **Permissions**: Camera (`NSCameraUsageDescription`) for scanning paper receipts locally on-device.

---

## Getting Started

1. Open `Expense-Tracker.xcodeproj` in Xcode.
2. Select your Apple Developer **Signing Team** on `MyApp`, `ExpenseWidgetsExtension`, `ShareExtension`, and `ExpenseTrackerTests`.
3. Ensure the **App Group** (`group.com.laypatel.expense-tracker`) matches your provisioning profile (update `AppGroupDefaults`, `WidgetSnapshotStore`, `WidgetSnapshotReader`, and `ShareIntakeQueue` if you rename the group identifier).
4. Build and run the `MyApp` scheme on a simulator or physical iPhone (Apple Intelligence features run on-device when `SystemLanguageModel.default.isAvailable`; all other devices automatically use the local deterministic/heuristic parser).

### Setting Up Automatic SMS Tracking (iPhone Shortcuts)
1. Open the **Shortcuts** app on your iPhone → **Automation** tab → tap **+**.
2. Choose **Message**.
3. Leave **Sender** empty, type a single space (`" "`) in **Message Contains**, and select **Run Immediately** (disable *Notify When Run*).
4. Tap **Next** → **New Blank Automation** → **Add Action** → search **Lay's ET** → select **Process Message for Expense**.
5. Map **Message Text** to `Shortcut Input (Content)` and **Sender** to `Shortcut Input (Sender)`.

> Non-transaction messages (personal chats, OTPs, promotional texts) are silently discarded in memory and never persisted.

---

## Running Tests

Run the `ExpenseTrackerTests` suite in Xcode (`⌘U`) or via `xcodebuild test`. The test suite (`ExpenseTrackerTests.swift`) verifies:
- Indian Rupee (`en_IN`) formatting (`INRFormatter`)
- Exact `Decimal` net spend calculation (`SpendingMath`), refund netting, pending exclusion, and internal transfer exclusion
- Billing cycle windows (including short-month day clamping like Feb 28/29) and quarterly/annual milestone windows
- UPI VPA extraction, gateway prefix stripping, and merchant alias precedence
- Cross-account internal transfer deduplication and 30-day refund linking (`MessageIngestionCoordinator.reconcileLinks`)
- Heuristic receipt OCR fallback parsing (`ReceiptOCRService`)
- UTF-8 BOM CSV and valid OpenXML `.xlsx` archive generation (`ExpenseExporterService`)
- Idempotent default category and merchant alias seeding (`PersistenceController`)

---

## Privacy

- **Zero Network Calls**: Message classification, Vision OCR, Apple Intelligence (`FoundationModels`) queries, and `.xlsx`/`.csv` exports run entirely on-device.
- **No Raw Message Leakage**: Non-transaction texts rejected by the pre-filter or AI triage are discarded immediately without saving; `AutomationStats` only stores aggregate counters (`totalChecked`, `totalLogged`, `totalIgnored`, `lastOutcome`).
