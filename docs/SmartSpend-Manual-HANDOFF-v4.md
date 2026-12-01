# SmartSpend Manual: Handoff v4 (supersedes v1, v2 and v3)

Start the next chat by uploading this file (and `docs/HANDOFF.md`, the developer handoff) and saying: "continue the SmartSpend manual from this handoff." Give Claude the doc link below.

## 1. Goal and rules
Brix (Lead Dev, Team Lucid Frame, Lorma Colleges CCSE) is finishing a **SmartSpend User & Developer Manual** for the capstone. App version **3.5.10 (build 138)**.
- Reply in **English only**, terse, no padding, treat the reader as capable (not a beginner).
- **Lean scope:** explain the core features briefly, skim the rest, encourage exploring. Avoid exhaustive screen-by-screen steps and volatile details.
- Privacy: crop the status bar; blur emails, real people's names, codes, links. Never put keys, SHA fingerprints, keystore info or verification codes in the manual.
- Ask at most one question per reply. Button and screen names must come from real screenshots.

## 2. Where things are
- **Manual (Claude Doc):** https://claude.ai/artifact/GcRZEDTRTwVtFvjJWQ98tx (project id `7e6b3eab-c216-4ed3-a135-7cf0f8f208d1`, body node `0c375e1d-2ee6`). Edit in place with the Docs `update` tool. Never create a second doc. Read the outline first; block ids change after edits.
- Images already embedded in the doc (12 figures as of v3 handoff). Figures 6, 11, 12 are PNG; the rest are JPEG. All are readable.
- Style references: VetBot User Manual (by user type, numbered steps, screenshots) and Produkto Elyukal User & Developer Manual (contents with page numbers, developer setup first).
- Developer facts: use `docs/HANDOFF.md` as the authoritative source (it was updated by Kiro as of v3.5.10).

## 3. Current doc state (as of v3 handoff — read the doc outline first; it may have changed)
Done:
- Front matter: cover, Who Is This For, Our Mission with not-financial-advice disclaimer, version note, Manual Guide, "How to read this manual".
- **Part I** Introduction: compact core feature list, requirements, install.
- **Part II User Guide** (lean): 1 Getting In (login options, register, verify email, setup, tour, tips), 2 Finding Your Way (bottom bar, Home, Wallets), 3 Logging Expenses, 4 Planning (Budgets, Allowance, Goals), 5 Debts and Installments, 6 Analytics, 7 Profile and Settings, 8 Other Tools (one table), 9 If Something Looks Off.
- **Part III Developer Guide:** overview and architecture diagram, data flow, AI system, database, setup, release, maintenance.
- **Appendix:** A version highlights, B FHS formula, C known limitations, D glossary, E team, F Record of Changes.
- Figures 1–12: flow diagram, sign-in, setup, bottom-bar map, Home and wallets, budgets, allowance and goals, debts, analytics, architecture, plus 2 new PNG figures.

## 4. Still to do
1. **Screenshots still missing:** Log Expense form, Peso chat, Scan Review, Profile, App Settings, Tools grid. Three `[Screenshots to add: ...]` slots remain in Part II (sections 3 and 7). Ask Brix to send as **one zip** (zips do not count toward the image limit).
2. **Update version references in the doc** from 3.5.8 to 3.5.10 (or leave as 3.5.8 if the screenshots still show that version — keep doc and screenshots consistent).
3. **New features since v3.5.8** that may need a mention in the manual (pick the ones user-facing enough to document): expense soft-delete with 30-day recycle bin, budget period flexibility (weekly/biweekly/daily), expense splits across categories, recurring skip/pause, analytics year-over-year comparison, savings goal monthly targets, price spike notifications, taxpayer type selector in BIR screen, tax filing history, wallet integrity system, email/phone OTP verification.
4. **Appendix B (FHS formula) and C (known limitations):** Recommend cutting B (formula is in HANDOFF.md for developers) and reducing C to one line. Wait for Brix's OK.
5. **Appendix E (team):** fill names, roles, adviser, contact email. Cover: add logos.
6. **Table of Contents and page numbers** when exporting to Word or PDF. Fill the "[Page numbers]" placeholder in the Manual Guide.

## 5. How to add an image to the doc (recipe)
1. Process screenshots with PIL: crop the top status bar (~105 px) and bottom gesture bar (~45 px), blur private areas, place 2–4 phones side by side (~340–420 px each) as one figure.
2. Upload to the doc: Artifact tool, `action: publish`, `url` = the doc link, `file_path` = the image, `asset: true`. Returns an asset id.
3. Create a blob: Docs `batch` with container `{kind:"project", id:"7e6b3eab-c216-4ed3-a135-7cf0f8f208d1"}` and member `{verb:"create", object:"blob", engine:"blob", payload:{asset:"<asset id>"}, "$lid":"x"}`. Returns a minted id.
4. Insert `![alt text](blob/<minted id>)` plus caption `*Figure N. ...*` with a Docs `update` (prose engine, insert after the target block).

## 6. App facts (verified from screenshots — v3.5.8 build)
- Login shows "Smart Spend", "Your AI financial assistant". Options: email/password, Forgot Password, Continue with Google, **Continue Without Account** (data stays on device), **Try Demo (Sample Data)**.
- Register: Full Name, Email, Password, Confirm Password → blocking **Verify your email** screen (Resend Email, Change Email; auto-advances on link click).
- Setup: 4 steps — role (General User, Student, Business Owner, Employed), income (Daily, Weekly, Bi-monthly, Monthly, Manual, optional), currency (34+ currencies), biggest challenge. Then a 5-slide tour.
- Bottom bar: **Home, Analytics, Peso (center), Tools, Profile**. Home has a Log Expense button, spending card, My Wallets card, Quick Access grid (9 tiles: Analytics, Bill Calendar, Goals, Debts & Plans, My Wallets, Budgets, Import, Recurring, Achievements), chat bar.
- Wallets: Cash on Hand, GCash, Maya, GrabPay, ShopeePay, Coins.ph, banks. Each has history, edit, delete. Wallet balances are now linked to expenses — deleting/editing an expense auto-adjusts the wallet.
- Budgets: 17 built-in categories (Food, Transportation, Bills, Shopping, Entertainment, Gaming, Health, Education, Personal Care, Clothing, Gifts, Travel, Pets, SSS, PhilHealth, Pag-IBIG, Others). Fixed ₱ or % of income. Period can be daily/weekly/biweekly/monthly.
- **Allowance** screen (not "Income"): This Month, All Time, Entries, By Source donut, Add Allowance. Can split income across wallets on entry.
- Goals: progress, days left, monthly saving tip, Add Contribution, history. Supports monthly contribution target with behind-schedule indicator.
- Debts: tabs I Owe / Owed to Me / Plans (Pay, Partial, Show schedule with variable amounts per period, payment history per debt).
- Analytics: FHS score card, heatmap, score history, projected next month, payment method, top merchants, Budget Envelopes, long-range forecast, 50/30/20, wants vs needs, debt-to-income, emergency fund, milestones, plain-English AI summary, market insights, AI Financial Advice. **Year-over-year comparison mode** added. Configurable comparison baseline (Last Month / 3-Month Avg / Same Month Last Year).
- Peso AI: 34 action types, 19 models, 150 messages/day (resets at UTC midnight = 8 AM PH time), "Auto · 150 left" in header.
- Tour tip: shake to undo Peso's last action (60 s); #hashtags; say amounts naturally in Taglish.
- BIR Tax screen: taxpayer type selector (non-VAT / VAT / professional / mixed-income), correct deadline sets per type, filing history with Mark-as-Filed.

## 7. Bugs and their status (updated by Kiro)

**Fixed in v3.5.9–v3.5.10 — no longer issues:**
1. ~~Goals show "₱23000.00" without comma~~ — fixed (now uses `CurrencyService.format`)
2. ~~Debt-to-Income 0.0% despite installment plans~~ — fixed (now includes installment plan monthly obligations)
3. ~~"Smart Spend pasted from your clipboard" toast on first Home load~~ — fixed (clipboard check deferred to AI tab open)
4. ~~Income vs Allowance naming inconsistency~~ — fixed ("Income / Allowance" in Tools grid)
5. ~~Daily Allowance shows monthly amount~~ — fixed (shows daily ÷ 22 when frequency = daily)
6. ~~Tour says 14 budget categories~~ — fixed (now says 17)
7. ~~Import hint says "tap Camera button above"~~ — fixed (now says "tap the Scan button above")
8. ~~AI stale summary on first load~~ — fixed (send/voice gated until context loads)

**Still open — note in manual or leave for Brix to decide:**
- **Two scores:** "Financial Health Score" (Home — financial outcomes) vs "Financial Management Score" (Analytics — SmartSpend usage behavior). These are intentionally different. The manual should mention both briefly with one sentence explaining the difference.
- **50/30/20 "Savings"** is leftover income, not a savings account balance — intentional. Add an explanatory note in the manual.
- **Hardcoded bank rate tips** have "(rates as of Nov 2026 — verify before depositing)" disclaimers added in v3.5.9. Manual should echo the same caveat.
- **Verification email is unbranded** — Firebase console setting, not a code fix. Brix needs to customize the template in Firebase Console → Authentication → Templates.
- **Goal Tracking 15/25** when goal has zero contributions — by design (needs ₱1+ contribution to score 25/25). Manual can note "add at least one contribution to any goal".
- **Currency step in onboarding blank** — inconclusive; Setup screen's currency step works correctly. If seen in practice, have user restart setup.
- **Declared income vs logged allowance mismatch** — user data issue, not a bug.

## 8. Key developer facts for the manual (from HANDOFF.md — verified correct as of v3.5.10)
- Flutter 3.41.6, SQLite schema v17, 190 ARB localization keys (English + Tagalog + Cebuano)
- 19 AI models across 5 providers (OpenRouter, Gemini, Groq, Cerebras, Local/Ollama)
- 15-model Auto fallback chain; 34 Peso action types
- 150 messages/day cap, resets UTC midnight (8 AM PH time)
- GCash/Maya SMS auto-import is **behind a debug flag** — not shipped to users, do not document as a live feature
- Flutter Web / PWA build exists; receipt scanning works on Android only
- App Lock: PIN + biometric (fingerprint / Face ID)
- Firebase Remote Config stores API keys (not in the APK)
- Source Available License (Non-Commercial) — not MIT, not fully open-source

## 9. Screenshot figure format (for consistency)
- Crop top status bar (~105 px) and bottom gesture bar (~45 px)
- 2 px light border
- 2–4 phones side by side as one figure, ~340–420 px each
- Figures 6, 11, 12 already PNG. Figures 1–5, 7–10 are JPEG — acceptable as-is
- Do not re-export old JPEGs as PNG (compression stays); only new screenshots should be PNG
