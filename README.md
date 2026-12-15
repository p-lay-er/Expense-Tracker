<p align="center">
  <img src="Images/logo.jpg" alt="The-tracker App Icon" width="96" />
</p>

# The-tracker (`TT`)

**Your financial data in your hands, at your fingertips — for free.**

I built **The-tracker (`TT`)** for myself because I got tired of manually logging every UPI coffee or trusting third-party cloud apps with my bank alerts. Since I'm already paying for the developer account and hosting to keep it running on my own iPhone, you might as well use it too.

Built specifically for how India actually pays — **UPI, RuPay-on-UPI, credit & debit cards, bank SMS alerts, refunds, and IPO mandates** — everything runs locally on your iPhone. **No sign-ups, no cloud sync, no subscriptions, and no one mining your financial history.**

---

## Why Use TT on Your iPhone

### 1. Set It Once, Log Every Rupee Automatically
Spend two minutes setting up an Apple Shortcuts automation and stop opening an app after every payment:
- **Zero-Effort SMS Parsing**: Whenever a bank or card alert hits your phone, TT pulls out the **₹ amount, merchant, payment mode, category, and card/account** in the background.
- **Spam & OTPs Stay Out**: Personal chats, OTPs, and bank loan/promo spam are dropped immediately in memory and never touch storage.
- **No Inflated Spend Totals**: Self-transfers between your own accounts and credit card bill payments are automatically marked as internal transfers so your monthly spend stays accurate.
- **Refunds Net Out Automatically**: Cashbacks, reversals, and refunds are netted against what you spent instead of messing up your numbers.

### 2. Log Any Way You Want in Seconds
- **Hands-Free Shortcuts**: Incoming bank SMS alerts log themselves silently.
- **Paste Any Message**: Copy an SMS or UPI alert and drop it straight into **Add Expense**.
- **Share from Anywhere**: Select a payment text in Messages, Mail, or WhatsApp and hit **Share → TT** to log it without switching apps.
- **Quick Manual Entry & Siri**: Add cash spends in two taps or say, *"Log an expense in TT."*

### 3. Built for Indian UPI, Cards & Messy Gateway Text
- Native **₹ (INR)** formatting (`en_IN`) across every screen, widget, and spreadsheet export.
- Recognizes UPI handles, **GPay, PhonePe, Paytm, CRED, BHIM**, and strips out noisy payment gateway prefixes (`RZP*`, `PAYU*`, `CASHFREE*`, `BILLDESK*`).
- Ships ready with **10 categories** (*Food & Dining, Groceries, Transport & Fuel, Bills & Recharge, Shopping, Subscriptions, Health & Pharmacy, Entertainment, Travel, Transfer & Other*) and **40+ Indian merchants** (Swiggy, Zomato, Zepto, Blinkit, Amazon, Flipkart, Uber, Ola, IRCTC, Jio, Airtel, and more).
- Customize categories, monthly budgets, merchant aliases, and auto-categorization rules however you want.

### 4. Ambiguous Alerts Never Corrupt Your Numbers
If a message looks questionable, TT holds it in **Needs Approval** instead of blindly adding it:
- **Approve** in one tap (and save a rule so similar alerts auto-log next time).
- **Mark as "Not a Txn"** to drop it and train the filter to ignore similar texts going forward.

### 5. Track Cards, Actual Billing Cycles & Fee-Waiver Milestones
- **Readable Card & Account Names**: Map cryptic digits like `XX1359` to *"HDFC Millennia"* or *"ICICI Savings"*.
- **Real Statement Cycles**: Track each credit card by its actual billing cycle (e.g., 15th to 14th) rather than just calendar months.
- **Milestone Progress**: Set **Monthly, Quarterly, or Annual** spend targets per card so you always know how close you are to fee waivers and reward tiers.

### 6. Keep IPO & UPI Money Blocks Separate
IPO applications and UPI mandates lock money in your account before it's actually spent. Track active **Blocked Funds** separately from monthly expenses until they're **Unblocked** or **Allotted & Deducted**.

### 7. Instant Answers & Visual Breakdowns — Offline
- **Charts That Make Sense**: Category breakdowns, daily spend trends, top merchants, and budget progress bars for any month.
- **Ask Your Data Anything**: Ask *"How much did I spend on groceries this month?"* or *"Which card is closest to its milestone?"* — answered locally using **on-device Apple Intelligence** (with fast deterministic fallbacks on every iPhone).

### 8. Home Screen Widgets & Siri Shortcuts
- **Monthly Spend Widget (Small)**: Glance at your net ₹ spend since the 1st of the month without opening the app.
- **Spend & Top Categories Widget (Medium)**: See your monthly total alongside your top 4 spending categories.
- **Voice Queries**: Ask Siri *"How much have I spent in TT?"* or *"Check my budget in TT"* anytime.

### 9. Take Your Data Out Anytime (`.xlsx` & `.csv`)
Your data isn't trapped in the app. Export the current month, any past month, or a custom date range as:
- **Excel Workbook (`.xlsx`)** with two clean sheets: **Transactions** and **Category Summary**.
- **CSV (`.csv`)** ready for Excel, Numbers, or Google Sheets.

---

## Screenshots

> Note: Sample placeholder data is shown in the preview screens below.

<p align="center">
  <img src="Images/Overview.PNG" alt="Overview Screen" width="220" />
  <img src="Images/Transactions.PNG" alt="Transactions Screen" width="220" />
  <img src="Images/Insight.PNG" alt="Insights Screen" width="220" />
</p>
<p align="center">
  <img src="Images/Settings-1.PNG" alt="Settings and Automation Screen" width="220" />
  <img src="Images/Settings-2.PNG" alt="Customization and Rules Screen" width="220" />
  <img src="Images/Categories&Budget.PNG" alt="Categories and Budgets Screen" width="220" />
  <img src="Images/widgets.PNG" alt="Home Screen Widgets" width="220" />
</p>

---

## 2-Minute Shortcuts Setup (Automatic SMS Logging)

Once **TT** is on your iPhone, wire up Apple's built-in **Shortcuts** automation once and forget about it:

1. Open **Shortcuts** on your iPhone → tap the **Automation** tab → tap **+**.
2. Pick **Message**.
3. Leave **Sender** blank, put a single space (`" "`) in **Message Contains**, pick **Run Immediately**, and turn off *Notify When Run*.
4. Tap **Next** → **New Blank Automation** → **Add Action** → search **TT** → choose **Process Message for Expense**.
5. Set **Message Text** to `Shortcut Input (Content)` and **Sender** to `Shortcut Input (Sender)`.

> **Privacy Guarantee:** Personal messages, OTPs, and promotional texts are filtered out immediately in memory and never stored.

---

## Your Data Stays Yours

- **100% On-Device**: Parsing, AI queries, charts, widgets, and Excel/CSV exports all run locally on your iPhone.
- **Zero Network Calls**: No servers, no analytics SDKs, no telemetry, and no account required.
- **Minimal Storage**: Only actual financial transactions (and aggregate counters like *Messages Checked* and *Transactions Logged*) are saved.

---

<details>
<summary><strong>Building from Source (Xcode)</strong></summary>

1. Open `The-tracker.xcodeproj` in Xcode.
2. Select your Apple Developer **Signing Team** for `The-tracker`, `The-trackerWidgetsExtension`, `ShareExtension`, and `The-trackerTests`.
3. Confirm the **App Group** (`group.com.the-tracker.app`) matches your provisioning profile.
4. Build and run the `The-tracker` scheme on your iPhone or Simulator (`⌘R`). Run unit tests with `⌘U`.

</details>
