# KatGaya: requirements

Status (2026-12-20): **Phases 1-5 built and installed; backup and restore tested on the phone.** Phase 6 (polish) is what's left. Branding: own icon and logo (lib/ui/widgets/brand.dart, tool/make_icon.py); Poppins is the app font (assets/fonts, SIL OFL).
- Phase 1: encrypted database, PIN/fingerprint lock, splash, five tabs, manual accounts/cards/transactions, Home overview, search (Home top bar), settings (gear on Home).
- Phase 2: SMS reading (last 3 months on first run, then new ones whenever the app is open), notification capture from picked apps (queued encrypted while locked), duplicate merging, self-transfer pairing, bank-balance correction, merchant→category learning, review screen.

Build phases:
1. Secure base + manual entry (done).
2. SMS & notification capture (built).
3. Email (IMAP): built 2026-12-20 for Gmail with an app password (enough_mail library, read-only EXAMINE + BODY.PEEK, imap.gmail.com:993 only). First check: 3 months of bank and shop mail, 13 months of insurance mail; then every 15 minutes at most while the app is open. Not yet tried on a real inbox.
4. Investments (built 2026-12-20: types, interest for PPF/EPF/FD/RD, linking payments, reminders on Home and in Investments), insurance, budgets, recurring.
5. Charts, export, backup (built 2026-12-20; search was done earlier):
   - Reports (More): spending by category (your own categories too, tap one for its payments), month by month spent vs income, daily spending with the average, net worth over 12 months. Every chart adds up to Home's month figures; refunds come off spending.
   - Export (More): Excel (.xlsx) or CSV for this/last month, financial year, last 12 months, everything or picked dates, saved through Android's "Save to" screen.
   - Backup (Settings): one encrypted file (SQLite3MultipleCiphers, key from the app PIN via PBKDF2-SHA256, 600,000 rounds, own salt per file), weekly when the app is unlocked, to a folder picked once. Restore checks the PIN, shows what the backup holds, then replaces everything in one transaction (nothing changes if it fails). Email passwords are not in backups.
6. Polish (last). Ideas set aside so far:
   - Bundle the official past small-savings rate tables (PPF, RD, NSC, SSY...) so an RD or PPF gets the rate of the quarter it was opened in, and PPF each year's rate.
   - FD/RD from booking messages: built 2026-12-20 (lib/capture/deposit_booking.dart). A booking text or email ("Your fixed deposit of INR 50000 with Utkarsh SFB is created", Stable Money; or a bank's with rate, tenure, maturity date) adds the FD, or fills in the one you added. The payment for an FD (bank SMS or statement line) becomes a transfer into it, never spending or a card bill; this also fixes payments captured before the FD was added. FDs missing a rate or maturity date get a reminder in Investments. Bank booking formats are untested (no real ones yet); FD emails that aren't read keep their first 300 characters in the mail log so the wording can be taught. SIP/NAV details still to do.
   - Stocks from a broker report: built 2026-12-20 for the Groww stocks P&L report (Excel). Its "Holdings as on" table becomes a "Groww stocks" investment valued at that day's closing prices; a newer report replaces it. Still to do: mutual funds (Groww, maybe Dhan) when there are some, and an AMFI NAV file for values between reports.
   - EPF from the EPFO member passbook PDF: built 2026-12-20 (no EPFO SMS arrive). One passbook per year, joined into one EPF per member ID; the same year again replaces it. Its screen shows two balances: the PF that's yours (your share and your employer's, with this year's interest estimated the EPFO way, matching the passbook's 2025-26 interest) and the pension (EPS), kept apart and not counted in your investments. Withdrawal rules are described, not worked out, as EPFO changed them in 2025 and 2026.
   - Optional automatic daily prices, only together with email, behind a switch that's off by default.
   - Use the larger local assistant model (picked from a file) to group payments into investments and insurance policies, where the rules aren't sure (e.g. two policies paid through one broker at similar premiums).
This is a personal Android app for me, family and friends. It is installed from an APK and never published.

---

## 1. Platform & branding
- Android only. Tested on a physical Android 15 phone, with no emulator.
- **App name: KatGaya.**
- **Splash screen:** shows a *random* funny tagline each time the app opens, drawn from a list of Hindi/Hinglish/English one-liners. Starter list (to be extended):
  - "Paisa ped pe nahi ugta. Mummy sahi kehti thi."
  - "Mahine ki 20 tareekh ko yahi sawaal aata hai: kahan gaya paisa?"
  - "Bas kar bhai, wallet ro raha hai."
  - "Swiggy ne phir se loot liya."
  - "Salary aayi, salary gayi. Beech mein kya hua? Yahan dekho."
  - "Har paisa ginenge, har kharcha yaad rakhenge."
  - "EMI hai, toh hum hain."
  - "Aaj ka kharcha, kal ka pachtawa."
  - "Sale thi, zaroori tha. Haan haan, pata hai."
  - "Your bank balance called. It wants to talk."
- **Look:** clean Material 3 with a teal/green accent. Light and dark mode follow the phone. Debits are shown in red and credits in green.
- **Currency:** ₹ (INR) only, with Indian number formatting (1,00,000).

## 2. Security & privacy (top priority)
- **Local-only data.** Everything is stored on the phone in an encrypted database (SQLCipher). Its key is generated on the phone and kept in the Android Keystore.
- **Internet only for email:**
  - The *only* network use is the read-only IMAP connection to the user's mail server, and only while the app is open.
  - No analytics, no crash reporting, no other servers.
  - The `INTERNET` permission exists solely for this feature, and the user can turn email sync off.
- **App lock:** fingerprint/face when the app opens, with a 4-digit app PIN as fallback (older 6-digit PINs keep working).
- **Re-lock** after **5 minutes** in the background.
- **Wrong PIN:** after 5 wrong tries, wait 30 s, and the wait grows longer each time after that. Data is never wiped.
- **Privacy on screen:** screenshots are blocked and the Recents preview is hidden (`FLAG_SECURE`).
- **No Android cloud backup** (`allowBackup=false`).
- **Stored securely:** the IMAP app password is kept in encrypted storage (Keystore) and never shown again after it is entered.

## 3. Automatic transaction capture (user grants each permission)
### 3.1 Sources
- **SMS:**
  - Read bank/UPI SMS from the inbox whenever the app is open and unlocked (including as they arrive while it's open). The encrypted database can't be written while locked, so nothing runs in the background. SMS from phone numbers (personal chats) are skipped.
  - First setup scans the **last 3 months** of the inbox.
- **Notifications:**
  - Read notifications only from **apps the user picks** (e.g. GPay, PhonePe, the bank app, Gmail).
  - Works offline, but sees only the preview text.
- **Email (IMAP + Gmail app password):**
  - Read-only.
  - Checked **when the app is opened**; nothing runs in the background.
  - Only emails from **bank, card, UPI, shopping and insurance senders** (Amazon, Flipkart, Swiggy, Zomato, Policybazaar, insurers…) are read. Order emails fill in *what* was bought.
  - **Insurance emails** (renewal notices, policy documents, premium receipts) fill in or update policies: policy number, type, cover (base and bonus), premium and renewal date.
- **Manual entry and correction** of any transaction. Each one has a debit/credit direction and one of these payment methods:
  - UPI
  - Debit/credit card
  - Net banking/NEFT/IMPS
  - Auto-debit/EMI/cheque

### 3.2 What gets extracted
- Debit or credit, and the amount.
- Account or card (last 4 digits), bank, and payment method.
- Merchant or UPI name/ID, and the UPI or ref number.
- Date and time.
- The balance after the transaction, when the bank includes it.
- Items/product, from order emails, where available.

### 3.3 Behaviour
- **Detected transactions:**
  - Added immediately with a guessed category.
  - A "new" badge marks them, and the user can edit or delete them.
- **Merchant → category learning:**
  - Starts from a built-in map (Swiggy → Food, Uber → Transport…).
  - Learns from the user's corrections.
- **Duplicates:** the same transaction seen in an SMS, a notification and an email is merged into one, matched by amount + time + ref number.
- **Ignored:** OTPs, promotions, failed transactions and reversed transactions. Refunds are recorded as credits.
- **Self-transfers detected automatically:**
  - Moving money bank → bank, paying a credit card bill, or funding an FD/RD/PPF/SIP is recorded as a **transfer**, not an expense.
  - The money moves between the user's own accounts.
- **Android 15 note:** before SMS and notification access can be granted, the user must turn on *App info → ⋮ → Allow restricted settings* once on each phone. The app shows a guided setup screen for this.

## 4. Accounts & cards
- **Multiple bank accounts:**
  - The user enters the opening balance once.
  - Detected transactions update the balance automatically.
  - When an SMS reports the bank's own balance, the app corrects itself to match.
  - Manual adjustments are allowed.
- **No cash wallet.** ATM withdrawals count as an expense.
- **Credit cards:**
  - A purchase is an **expense on the day it is made** and adds to that card's due.
  - Paying the bill is a transfer from a bank account that reduces the due.
  - Track the limit, the current due, the statement/due dates and the available limit.
  - Remind before the due date.

## 5. Investments
- **Types:**
  - EPF/EPFO
  - FD/RD
  - PPF, NPS
  - Bonds (govt/corporate/SGB)
  - Mutual funds, stocks, gold
- **Full details per investment:**
  - Amount invested, institution, interest/coupon rate, start and maturity dates.
  - Contributions over time.
- **Current value:**
  - Calculated automatically for FD/RD/PPF/bonds.
  - Entered by hand for market-linked items, since the app can't fetch prices without the internet.
- **Reminders** before maturity, and for yearly PPF/NPS contribution deadlines.

## 6. Insurance
- **Policy basics:**
  - Type: health, bike, car, life, term…
  - Insurer, policy number, who or what is covered, sum insured.
- **Premium & renewal:** premium amount and how often it's paid, renewal/expiry date, and a reminder before renewal.
- **Auto-detect premium payments** in SMS/email and link them to the policy (built 2026-12-20):
  - Payments are grouped by payee, even when the bank cuts the name short ("PolicyBa"), and by premium size, so different policies bought through one broker stay apart.
  - A payment that mentions the policy number always counts as that policy's.
  - "Same policy as…" links payments by hand; "Not a policy" hides them. Each payment's message can be seen before deciding.
  - Cover is stored as cover now (base plus no-claim bonus) and base cover.
- **"Open app" button:**
  - Each policy can link to an installed app (e.g. Policybazaar, or the insurer's app) and open it directly, if it's installed.
  - The app list is read locally, with no internet.
- **On Home:** its own card showing total cover, yearly premiums and the next renewal. **Not** counted as invested money.

## 7. Spending, income, budgets, recurring
- **Expenses and income**, with categories: a starter list of Indian categories that the user can add to, rename or hide.
- **Summaries & charts:**
  - Monthly total, per-day average, spending by category, and month switching.
  - Income − expenses = balance.
- **Budgets:**
  - One overall monthly budget, plus optional per-category budgets.
  - A notification at **80%** and **100%**.
- **Recurring items** (rent, SIPs, EMIs, subscriptions, salary):
  - Reminders before they're due.
  - Matched automatically when the SMS arrives.

## 8. Home & navigation
- **Bottom tabs:**
  - Home
  - Transactions
  - Accounts & Cards
  - Investments
  - More: features only (budgets, insurance, reports, recurring, export). Settings open from the gear on Home; search from the 🔍 on Home.
- **Home = money overview:**
  - **Spendable** = bank balances + credit-card **available** limit. The credit part has its own "Credit available" label.
  - **Invested** total.
  - **Card dues.**
  - This month's spending vs budget.
  - The insurance card.
  - Recent transactions.

## 9. Extras
- **Search & filters:** merchant, amount, account, category, tag, date.
- **Tags & notes** on transactions (e.g. `#trip-goa`).
- **Export to Excel/CSV** for a date range.

## 10. Backup
- Manual encrypted export any time.
- An **automatic weekly encrypted backup** to a folder the user chooses on the phone.
- The backup is protected by a password and can be restored on a new phone.
