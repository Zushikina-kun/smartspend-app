# Changelog

All notable changes to SmartSpend are documented here.

## [3.5.16] - 2026-12-08

### Added
- **Smart alerts system** — proactive notifications across six alert types:
  - **Fuel price spike alert** — fires when pump-price data shows a significant increase; links to the fuel price screen.
  - **Installment due reminder** — notifies 3 days before an installment payment is due.
  - **Paluwagan contribution reminder** — fires before each scheduled contribution date using the new `next_contribution_date` column.
  - **Government contribution deadlines** — SSS, PhilHealth, and Pag-IBIG deadline reminders so contributions are never missed.
  - **Exchange rate movement alert** — fires when the PHP depreciates ≥2% against any tracked currency since the last check.
  - **Goal momentum notifications** — alerts when a savings goal is on-track, falling behind, or completed.
  - **Net worth milestone alerts** — fires once per milestone level (e.g. ₱100K, ₱500K, ₱1M net worth) to celebrate financial progress.
- **BIR 1701Q date corrections** — quarterly income tax deadlines corrected to May 15 / Aug 15 / Nov 15 / Feb 15 (were previously off by one day in some cases).
- **LTO registration renewal reminder** — reminder fires on January 31 for vehicle registration renewal.
- **BIR 2306/2307 withholding certificate reminder** — fires on the 10th of each month.
- **BIR 2550M monthly VAT reminder** — fires on the 20th of each month for VAT-registered taxpayers.
- **Home screen smart cards** — five new contextual chips and cards surface on the home screen:
  - Installment due chip (upcoming payment)
  - Government contributions deadline chip
  - Fuel spike card (links to fuel price detail)
  - Early payoff opportunity card (when ahead on an installment)
  - High DTI warning card (when debt-to-income ratio exceeds threshold)
- **DB migrations:**
  - `paluwagan` table: `next_contribution_date` and `payout_round` columns added for smarter contribution scheduling.
  - `installment_plans` table: `credit_limit` column added to support credit utilization tracking.

### Fixed
- **2 null-assignment analyze errors** — two static analysis null-assignment warnings resolved; `flutter analyze` now reports 0 errors.

## [3.5.15] - 2026-12-07

### Fixed (tests & polish)
- **Bulk round-up query** — round-up contribution aggregation now queries all goals in a single pass instead of per-goal N+1 queries.
- **History caps raised 50 → 200** — transaction history caps increased from 50 to 200 rows across wallets, recurring items, and general history views.
- **Round-up chip hidden on completed goals** — the round-up contribution chip is no longer shown on goals that are already completed.
- **New tests** — unit tests added for RemittanceService back-fill logic, SssService contribution table floor guard, and DoeService fuel-price cache expiry (Tuesday 06:00 PHT).

## [3.5.14] - 2026-12-07

### Added
- **Remittance Tracker: live cached exchange rates** — `CurrencyService` now fetches live mid-market rates from open.er-api.com and caches them in SharedPreferences. The rate display shows "Rate: 1 USD = ₱X as of [date]" with a mid-market disclaimer. Falls back to reference rates when the cache is empty (e.g. offline on first open).
- **Remittance Tracker: 10-corridor OFW currency list** — USD, SAR, AED, SGD, HKD, JPY, GBP, EUR, KRW, QAR (up from the previous partial list).
- **Market Insights: OFW row** — SAR, AED, HKD, KRW added alongside the existing USD/SGD/EUR/JPY columns in the Market Insights card.
- **Peso AI `convert_currency` action** — 57 currencies, PHP-pivot math. Falls back to reference rates with an offline disclaimer when live rates are unavailable.
- **Bank comparison rates "as of [month]" label** — `BankComparisonScreen` now labels all rate figures with the month they were last updated so users can see freshness at a glance.

### Changed
- **Fuel price feed replaced** — the dead DOE scraper is removed. Fuel prices now show honest reference ranges (RON 91 ~₱62–68/L, Diesel ~₱59–65/L) sourced from DOE published pump-price advisories. Cache expires every Tuesday at 06:00 PHT per RA 8479 (weekly adjustment schedule). Pull-to-refresh shows a SnackBar; the banner now explains the weekly adjustment schedule.
- **Government Contributions rates corrected and sourced:**
  - **PhilHealth** — 5% premium rate with ₱10,000 monthly floor and ₱100,000 ceiling per PhilHealth Circular 2023-0014 (effective June 2023). Effectivity date and verify-at-source link shown.
  - **Pag-IBIG** — 1% (≤₱1,500 MSC) / 2% (>₱1,500 MSC) employee rate + ₱200 employer cap per RA 9679. Effectivity date and verify-at-source link shown.
  - **SSS** — contribution table extended to MSC ₱30,000 with an explicit ₱4,000 MSC floor guard per SSS Circular 2023-001 (effective January 2023). Effectivity date and verify-at-source link shown.
  - **BIR TRAIN Law** — income tax brackets labelled with RA 10963 reference (effective January 2023). Effectivity date and verify-at-source link shown.

### Fixed
- **Pre-migration remittance `amount_php` back-filled** — existing remittance rows with a null `amount_php` are back-filled on first open using fallback reference rates so historical records display a peso amount.

## [3.5.13] - 2026-12-07

### Fixed (code quality / polish)
- **Deduplicated paused-filter helper**: recurring "paused" filtering logic shared across screens now lives in one helper instead of being duplicated per screen.
- **Price Intelligence sentinel cleanup**: price intelligence status checks no longer rely on ad-hoc sentinel values; cleanup applied consistently across aggregation and detection paths.
- **Round-ups counted in goal progress**: round-up contributions are now included in goal progress, shortfall calculations, and the monthly reminder guard, so goals that are on track via round-ups are no longer flagged behind schedule.
- **Memoized FutureBuilder DB queries**: FutureBuilder queries that hit the database on every rebuild are now memoized, eliminating redundant query load on screen rebuilds.
## [3.5.12] - 2026-12-07

### Added
- **Tools & Hub full-screen route**: the Tools & Hub screen is now a full-screen route with working back navigation (was a nested panel where back did not work).
- **Analytics contextual action buttons**: Analytics cards now offer contextual actions — debt payoff, budget filter, and emergency fund goal — jumping straight to the relevant tool.
- **Cross-screen contextual navigation**: the app is now interconnected end to end:
  - Tax deadline card navigates to its filing action.
  - Recurring "due" chip jumps to the due item.
  - Budget cards offer "View transactions" (filtered list) and "Ask Peso" actions.
  - Savings goals' round-up chip opens the goal's round-up contributions.
  - Debt cards offer a "Simulate payoff" action.
  - Wallet cards link to their full history.
- **Peso system prompt updated** to document the 8 ux-synergy feature groups so the assistant can route users to them.
### Fixed
- **Paused recurring items excluded** from the Bill Calendar and Cash Flow Forecast (paused rules no longer generate phantom due dates).
- **Net Worth & DTI use installment schedule amounts**: net worth liabilities and analytics DTI now sum pending installment schedule rows when a payment schedule is available, instead of relying only on `monthly_payment`.
- **Price Intelligence soft-delete guard**: soft-deleted expenses are excluded from price intelligence aggregation and recurring detection.
- **Bills-due chip excludes income recurring items** (review issue 1).
- **Net worth installment liability sums pending schedule rows** (review issue 2).
- **initialCategory no longer resets to "All"** for empty categories and is applied before `_load` so the list is actually filtered (review issue 3).
- **Round-up chip cached per goal** instead of re-queried on every rebuild (review issue 4).
- **Goal reminder scheduled once per goal per month** (integration-fixes issue 1).
## [3.5.11] - 2026-12-06

### Added
- **Price Intelligence added to Tools & Hub** (was unreachable from the hub).
- **Interconnected features**: price alert navigation, debt payment expense link, tax filing expense offer, and goal notifications wired.
- **Installment plan rebate tracking**: record rebates with an early-payoff calculator using Rule of 78s interest savings.
- **Recurring card context menu**: skip/pause now visible without the swipe gesture (⋮ menu).
- **Peso system prompt** updated with 7 missing features (recycle bin, debt history, tax filing, budget periods, recurring skip/pause, wallet audit, investment refresh).
### Fixed
- Rebate insert schema (column names, schedule_id, created_at), expense link filters to the actual expense, goal notification wiring, and recurring menu prompt copy from the integration-fixes review loop (commits 4199b4b, 15488f3, 8dea427, 2a51b9c).
- Goal notification shortfall guard — reminder skipped when this month's contributions already meet the target.

## [3.5.10] - 2026-11-29

### Added
- **Backdate warning (B-4)**: inline dismissible note in AddExpenseScreen when the expense date is >7 days ago but still in the current month and a budget exists for the selected category. Triggers on date, category, and keyword auto-suggest changes.
- **Configurable comparison baseline (A-2)**: Analytics category breakdown now has a popup menu to choose between "vs Last Month" (default), "vs 3-Month Average", or "vs Same Month Last Year". 3-month average divides by actual months with data.
- **Paluwagan per-member variable contributions (PAL-1)**: add/edit dialog gets a "Variable contributions" toggle revealing per-member rows (name + ₱ amount + payout round); card shows per-member breakdown when set; switching back to uniform correctly clears the JSON.

### Fixed
- **AI stale context gate (Bug 4)**: send button, keyboard submit, and voice mic are disabled while context is loading. Hint text shows "Loading context…" until ready. Eliminates stale "spent ₱70" responses on first message.

## [3.5.9] - 2026-11-24

### Added (Next Sprint — 13 features)
- **Recurring skip/pause per period**: individual entries can be skipped or paused for a specific period without deleting the recurring rule.
- **Recurring: biweekly / quarterly / every-N-days frequencies**: `RecurringScreen` and `RecurringHelper` now support `biweekly`, `quarterly`, and `every_n_days` frequency options in addition to `monthly` and `weekly`.
- **Recurring execution history log** (`recurring_log` table): every generated expense is linked back to its recurring rule; history viewable per card.
- **Net worth: snapshot triggers on first open of any new month** (not just 1st): `NetWorthScreen` detects month boundary on open and writes a snapshot even if the user skipped the 1st.
- **Net worth: 12-month chart history**: `NetWorthScreen` chart now plots the last 12 monthly snapshots.
- **Asset value history with sparkline** (`asset_value_history` table): every manual asset-value edit is recorded; each asset card shows a mini sparkline.
- **Analytics: year-over-year comparison mode**: grouped bar chart showing this year vs last year by month; accessible via period selector in `AnalyticsScreen`.
- **Savings goals: monthly contribution target**: each goal now accepts a `monthly_target` amount; a behind-schedule indicator appears when the month's contributions fall short; auto-remind notification fires when the target is missed.
- **Price Intelligence: price spike notification** after expense scan: configurable threshold (5–50%); fires a local notification when a scanned price exceeds the last known price by more than the threshold.
- **Debt tracker: individual payment history per card** (`debt_payments` table): each payment is recorded with amount, date, and running total; viewable in a history sheet per debt card.
- **Expenses: field-level edit audit trail** (`expense_edit_history` table): every field change on an expense (amount, category, note, etc.) is recorded with old value, new value, timestamp, and acting user.
- **Expenses: split across categories / payment methods** (`expense_splits` table): one receipt can be split into multiple line items with different categories or payment methods.
- **Budgets: period flexibility** — weekly, biweekly, and daily budget periods supported alongside monthly in `BudgetScreen` and `ScoreService`.
- **Investments: price history table** (`investment_price_history` table): stores historical price points per investment; `InvestmentScreen` chart uses this history.
- **Investments: PSE stocks refresh** via phisix-api3 and **CoinGecko crypto refresh** (correct slugs: BTC→bitcoin, ETH→ethereum, etc.).

### Fixed (14 consistency fixes)
- **Goals currency formatting consistency**: all goal amounts now display as `₱23,000.00` (was `₱23000.00`).
- **Debt-to-income ratio now includes installment plan monthly obligations** in the total debt service calculation.
- **Clipboard "pasted" toast deferred**: toast no longer fires immediately on AI screen open; it now fires only after the AI tab is actually opened and the pasted text is consumed.
- **Income / Allowance label consistency**: unified across all screens — context-aware label (Allowance for students/dependents, Income for employed users).
- **Daily allowance shows daily amount**: Profile and Home cards now display the actual daily figure, not the monthly equivalent.
- **FHS vs FMS distinction clarified**: both cards now carry subtitles explaining the difference (FHS = Financial Health Score, FMS = Financial Management Style).
- **Tour updated from 14 to 17 built-in budget categories**: `FeatureTour` text corrected.
- **Import screen hint corrected**: hint text changed from "Camera button" to "Scan" to match the actual UI label.
- **50/30/20 and Want/Need cards**: both now show a classification method note explaining how categories are assigned to Needs vs Wants.
- **Bank rate figures have "as of Nov 2026" disclaimers**: `BankComparisonScreen` rate table footnotes updated.
- **FMS goal tracking reason text clarified**: the auto-generated reason string in FMS cards is now plain-language and unambiguous.
- **Expense splits batch-loaded**: `EditExpenseScreen` and `TransactionsScreen` load split rows in a single DB query instead of one per row.
- **CoinGecko crypto API uses correct slugs**: `BTC` → `bitcoin`, `ETH` → `ethereum`, `ADA` → `cardano`, etc.; previous slugs returned 404s.
- **Orphaned audit-trail and split rows deleted when expense is deleted**: `DBService.deleteExpense()` now cascades to `expense_edit_history` and `expense_splits`.

### Changed
- **README**: version bumped to v3.5.8, AI model count updated to 19, currency count updated to 34+.
- **Website**: defense banner updated; changelog entries through v3.5.8 added; provider count corrected to 5.

## [3.5.8] - 2026-11-23

### Added
- **Email verification flow** (`EmailVerificationScreen`): after registration, users verify their email via Firebase link; unverified users see a dismissible banner on login.
- **Phone OTP verification** (`PhoneOtpScreen`): Firebase SMS OTP when adding or changing phone number in Profile (uses `pinput` widget).
- **Wallet integrity system**: every expense records `wallet_id` / `wallet_deducted`; deleting an expense auto-reverses its wallet deduction; editing an amount adjusts the wallet delta.
- **Biometric / PIN gate on wallet balance edits**: sensitive operations (manual balance edit, snapshot restore) require biometric or PIN confirmation via `local_auth`.
- **Wallet audit & recovery**: `last_verified_balance` column tracks last confirmed balance; divergence indicator (⚠️) appears when drift is detected; "Restore to snapshot" button in wallet history with filter chips (All / Manual / Auto-deduct / Transfers).
- **Flexible installment payment schedules**: `payment_schedule_json` on `installment_plans` overrides `monthly_payment` per period; supports variable BNPL promo amounts (e.g. months 1–3 = ₱2,200, months 4–12 = ₱1,600).
- **Installment payment ledger**: `installment_schedule` and `installment_payments` tables with overpayment credit carry-forward across multiple future periods.
- **Taxpayer type selector** in Tax screen (non-VAT / VAT / professional / mixed-income) with correct BIR deadline sets per type.
- **Tax filing history** (`tax_filings` table): "Mark as Filed" button on each deadline; records amount paid + reference number; History tab shows all past filings.
- **Income wallet allocation**: income entries support splitting across multiple wallets (`wallet_allocations` JSON); wallets update on save.
- **Income entry history log** (`income_entry_history` table): inserts and deletes are audited; history button in IncomeScreen.
- **Round-up contribution reversal**: when an expense with a round-up contribution is deleted, the savings goal balance is automatically reversed.
- **Budget rollover auto-applied**: `BudgetScreen._loadData()` checks `rollover_applied_month` and applies `applyMonthlyRollover()` on first open of a new month; rollover credit shown per budget card.
- **Expense soft-delete with 30-day recycle bin**: `deleted_at` column on expenses; `deleteExpense()` soft-deletes; "🗑 Recently Deleted" filter chip in Transactions; Restore and Purge buttons; auto-purge after 30 days (Firestore tombstoned on purge).
- **Bulk expense delete undo**: `UndoService` extended to `delete_expense_batch` — all selected expenses can be restored within the undo window.
- **Income edit capability**: `DBService.updateIncome()` added; long-press edit in IncomeScreen with before/after confirmation.
- **Analytics CSV export scoped to current period**: export now reflects the active chart period, not all-time history.
- **Per-product price trend chart**: tapping a product in Price Intelligence shows a `fl_chart` LineChart with historical price points.
- **Manual price entry**: FAB in Price Intelligence to log a price without a receipt (wet market, cash purchases).
- **Recurring multi-month catch-up**: "Log All Due" loops until `next_date > now`; shows "Logged N payments" snackbar.
- **Goal edit balance protection**: "Already Saved" field is read-only when editing; separate Adjust/Withdraw action with confirmation required.

### Fixed
- **BIR Q4 / Annual ITR deadline year double-increment** (Critical): Q4 (Jan 30) and Annual ITR (Apr 15) were showing year+2 dates in January–April due to hardcoded `year+1` + roll-forward logic.
- **Installment plan liabilities invisible to Net Worth** (Critical): remaining plan balances now included in `_totalLiabilities` calculation.
- Controller disposal memory leaks in wallet-allocation bottom sheet.
- Restore snapshot correctly re-applies wallet deductions and goal round-up contributions.
- Soft-deleted expenses tombstoned in Firestore on 30-day purge.
- Deduplication in `insertExpense()` excludes soft-deleted rows.
- Composite UNIQUE key on `tax_filings(deadline_date, period_label)` prevents same-date collision.
- Amount validation in tax filing dialog prevents ₱0 entries.

## [3.5.7] - 2026-11-23

### Added
- **AI context expanded**: full current-month expense list (up to 100 entries) passed to AI context; deduped from all-time block.
- **Token limits raised**: `_estimateMaxTokens` cap removed (was 1400 tokens); scales to 3000 for multi-item responses; "Response was trimmed" errors significantly reduced.
- **Wallet deduct threshold setting**: configurable minimum amount (default ₱10) below which the deduct confirmation dialog is skipped; slider in Settings.

### Fixed
- Truncated expense names from partial AI responses (e.g. "For Nov 2 (") now rejected by name validation guards.
- `log_multiple_expenses` action now validates each item name individually.
- Context deduplication: current-month expenses no longer appear in both the month block and the all-time block.

## [3.5.6] - 2026-11-23

### Added
- **Cebuano (Bisaya) localization**: 190 translation keys; "Cebuano (Bisaya)" option in Settings language selector.
- **Full localization coverage**: all 55 screens now use `AppLocalizations` (was 3 screens).
- **Dynamic app versioning**: `package_info_plus` reads the actual installed version at runtime; `kAppVersion` is never stale after an update.

## [3.5.5] - 2026-11-23

### Added
- **Tagalog (Filipino) localization**: 90+ ARB keys across home, settings, add expense, navigation; language selector in Settings (English / Filipino) with persistent choice; `flutter_localizations` wired into MaterialApp.
- **Automated test suite**: 82 tests covering AppConfig model routing, BIR deadlines, currency formatting, rate limits, price intelligence.
- **Flutter Web / PWA (Option A)**: `sqflite_common_ffi_web` for in-browser SQLite; `kIsWeb` guards for OCR/notifications/biometric/shake; browser download API for exports; `manifest.json` with SmartSpend branding.

### Fixed
- PHP currency formatting now uses `NumberFormat('#,##0.00')` — displays ₱1,234.56 instead of ₱1235.

## [3.5.4] - 2026-11-22

### Added
- **Firebase Analytics**: model usage, OCR, voice, AI chat, and feature-entry events (no PII).
- **OpenRouter rate-limit warning UX**: amber banner in AI chat when < 100 daily requests remain.
- **`flutter analyze` CI workflow**: runs on every push/PR to master.

### Fixed
- 15 "Ship Now" items from comprehensive audit: OCR/voice model routing wired, Cerebras excluded from fast pool, SMS toggle hidden, stable APK asset names for website downloads, website version badges, README model counts, `_buildComingSoonSection` renamed, score history comment cleaned up.
- Analyze CI: switched from outdated `app_config.dart.example` to committed stub.
- Research findings section centered on website.
- CHANGELOG updated through v3.5.3.

## [3.5.3] - 2026-11-22

### Added
- **Firebase Analytics**: model usage, OCR scan, voice command, AI chat, and feature-entry events (no PII — model IDs and boolean success only).
- **OpenRouter rate-limit warning UX**: amber dismissible banner in AI chat when fewer than 100 daily requests remain; auto-reads `X-RateLimit-Remaining` header from every OpenRouter call.
- **Analyze CI workflow** (`.github/workflows/analyze.yml`): runs `flutter analyze --no-fatal-infos` on every push/PR to `master`.
- Stable APK asset names (`SmartSpend-latest-*.apk`) in release workflow and website download links — links now survive version bumps.

### Fixed
- **OCR model routing**: `BankImportScreen._parse()` and `BatchImageImportScreen` now wrap the LLM parse call with `OCRService.preferredModelForOcr()` / try-finally restore, ensuring vision-capable models are used for receipt and screenshot parsing.
- **Voice model routing**: `_startVoiceInput` in `ai_screen.dart` now wraps `await _send()` with `PesoVoiceService.preferredModelForVoice()` / try-finally restore, using the fastest available model for voice commands.
- **Cerebras excluded from fast pool**: `isFast` changed to `false` for `cerebras_120b` (5 RPM free-tier cap makes it unsuitable for voice latency).
- **SMS Auto-sync toggle hidden** behind `kDebugMode` until the SMS MethodChannel is implemented; Notification Access card likewise hidden.
- Website version badges updated: `v3.5.0`/`v3.5.1` → `v3.5.3` across hero meta, SUS stat, screenshots section, research findings title, and download version note.
- README model counts corrected: "20 AI Models" → 16; "16-model fallback chain" → 15; Cerebras `Fast` column ⚡ → —.

### Changed
- `_buildComingSoonSection` renamed to `_buildResearchFindingsSection`; call-site comment updated to `// Research Findings — SUS 61.83, N=30`.
- Score-history comment: "placeholder" → "empty state".

### Technical
- `firebase_analytics: ^11.3.0` added to `pubspec.yaml`.
- New services: `AnalyticsService`, `RateLimitService`.

## [3.5.2] - 2026-11-22

### Fixed
- Corrected OpenRouter model IDs — removed invalid `:free` suffixes that caused 404 errors.
- Continuous fallback chain walks all 15 models without stopping on the first failure.
- CI: split `APP_CONFIG_DART` secret into A+B parts to stay within GitHub secret size limits.

### Changed
- Website: alignment, background canvas, and version-badge layout fixes.
- Research section title centering corrected.

### Technical
- Version: 3.5.1+129 → 3.5.2+130.

## [3.5.1] - 2026-11-22

### Fixed
- Update cache now invalidates on version change (previously stale cache persisted across upgrades).
- Voice input uses a `Completer` to await the final speech result — fixes the empty-voice-result bug where the input text was sent before speech recognition finished.

### Technical
- Cache TTL: 6 hours.
- Version: 3.5.0+128 → 3.5.1+129.

## [3.5.0] - 2026-11-22

### Added
- Investment portfolio tracker with real-time PnL.
- Smart recurring expense detector.
- BIR quarterly tax reminders + Tax screen (income tax estimator, percentage tax calculator).
- Multi-currency support — 57 currencies.
- Price Intelligence Phase 2: price history charts, trend alerts, best-deal finder.
- Notification listener service + GCash/Maya SMS parsing.
- Authentic app theming + Peso SVG mascot.
- Savings streak and weekly challenges.
- Government receipt OCR detection.
- Net worth tracker.

### Technical
- Version: 3.4.0+127 → 3.5.0+128.

## [3.4.0] - 2026-11-21

### Added
- Cash Flow Forecasting (FEAT-001).
- Price Intelligence Phase 1 (FEAT-002).
- eGov contributions: SSS, PhilHealth, Pag-IBIG screens (FEAT-003/4/5).
- Bill payment reminders (FEAT-006).
- OFW remittance tracker (FEAT-007).
- Balikbayan box tracker (FEAT-008).
- Auto-categorization (FEAT-009).
- Transaction filters (FEAT-010).
- Debt payoff calculator (FEAT-011).
- Animated goal progress (FEAT-012).
- Spending insights dashboard (FEAT-013).
- CSV export (FEAT-014).
- Backup/restore JSON (FEAT-015).
- Spending heatmap.

### Technical
- `kAppVersion` → 3.4.0.
- Version: 3.3.9+126 → 3.4.0+127.

## [3.3.9] - 2026-11-21

### Added
- 7 individual OpenRouter free models added to the model list.
- OpenRouter HTTP headers (`HTTP-Referer`, `X-Title`) applied to all `or_*` model requests.
- Safe-to-Spend dashboard card.

### Fixed
- Model-selector scrolling issues resolved.

### Changed
- README: "16 AI models" → "18 AI models" (later corrected to 16 in v3.5.3).

### Technical
- Version: 3.3.8+125 → 3.3.9+126.

## [3.3.8] - 2026-11-20

### Fixed
- Global search rewritten: uses `textContent`, fires on `DOMContentLoaded`, deduplicates results.
- OpenRouter blocked from background AI tasks (budget analysis, nudges) to conserve free quota.
- Empty-key fallback: app no longer silently falls back to Groq when OpenRouter key is blank.
- 25 new reviewer Q&A entries added.

### Technical
- Version: 3.3.7+124 → 3.3.8+125.

## [3.3.7] - 2026-11-20

### Changed
- AI reliability overhaul: Gemini is tried first; OpenRouter moved to last in the fallback order.
- Reviewer HTML updated with 13-provider fallback chain.

### Technical
- Version: 3.3.6+123 → 3.3.7+124.

## [3.3.6] - 2026-11-19

### Added
- OpenRouter 5-model internal fallback chain (tries multiple models before giving up).

### Fixed
- Corrected OpenRouter model ID to `gemma-4-31b-it:free`.

### Technical
- Version: 3.3.5+122 → 3.3.6+123.

## [3.3.5] - 2026-11-19

### Fixed
- Critical null-content crash: app no longer crashes when the AI returns a null body.
- OpenRouter reviewer model changed to Gemma for better reliability.
- Defense time rescheduled to 11:00 AM in HTML.

### Technical
- Version: 3.3.4+121 → 3.3.5+122.

## [3.3.4] - 2026-11-19

### Changed
- Reviewer Q&A reordered — most important questions shown first.
- Core Essentials tab added: plain-language fundamentals for evaluators.
- Overstated uniqueness claims corrected; "first Filipino app" claim removed.
- Version Discrepancy block updated to reference v3.3.3.

### Technical
- Version: 3.3.3+120 → 3.3.4+121.

## [3.3.3] - 2026-11-18

### Fixed (Final Defense Audit)
- Reviewer HTML `<title>` tag updated from v3.3.0 to v3.3.3
- Reviewer Version Discrepancy section: 4× v3.3.1 → v3.3.3
- Reviewer auto-update Q&A: added panel tip for browser fallback on Android 7+
- README note updated from v3.3.1 → v3.3.3
- README Research section: "November 16" → "November 20"
- index.html Research Complete banner: "November 16" → "November 20"
- Duplicate `_spentInPeriod` assignment in `home_screen.dart` removed
- WhatsNew screen `_version` and `_prefKey` updated to 3.3.3

### Added
- CHANGELOG entries for v3.3.1 and v3.3.2 (were missing)

### Technical
- Version: 3.3.2+119 → 3.3.3+120

---

## [3.3.2] - 2026-11-17

### Added
- **In-app auto-update checker** — detects new GitHub releases automatically on startup (3-sec non-blocking delay)
- **Auto-download APK with progress bar** — downloads arm64-v8a APK directly to app cache using `dio` with real-time progress
- **Android package installer trigger** — launches installer after download; falls back to GitHub releases page on Android 7+ (file URI restriction)
- **Settings → Check for Updates tile** — shows current version + update status; force re-check button clears 24-hr cache
- **About screen version badge** — "✓ Up to date" or "🆕 Update available" next to version number
- **New permission:** `REQUEST_INSTALL_PACKAGES` in AndroidManifest
- **FileProvider** configured for APK sharing (`file_provider_paths.xml`)

### Fixed
- `WhatsNew` screen `_version` and `_prefKey` updated to 3.3.2
- Duplicate `_spentInPeriod` assignment in home screen removed (code smell)
- GCash example amounts in `llm_service.dart` clarified as illustrative, not user data

### Technical
- New: `lib/services/update_service.dart` (UpdateService, UpdateInfo, DownloadProgress)
- New: `android/app/src/main/res/xml/file_provider_paths.xml`
- Added: `dio: ^5.4.0` to pubspec.yaml
- Version: 3.3.1+118 → 3.3.2+119

---

## [3.3.1] - 2026-11-17

### Added
- **Quick Stats and streak badge moved to top of home screen** — now immediately visible after balance card without scrolling
- **Reviewer: Research Relevance block** — "Why Our Research Matters" highlighted panel with 7 reasons to pass
- **Reviewer: Version Discrepancy block** — 6 Q&A covering every version mismatch question (manuscript vs app)
- **Reviewer: global search bar** permanently visible above all tabs, searches all 4 tabs simultaneously

### Changed
- kAppVersion → 3.3.1
- Defense date updated to November 20 throughout reviewer

### Technical
- Version: 3.3.0+117 → 3.3.1+118

---

## [3.3.0] - 2026-11-17

### Added
- **Payday-cycle budget reset** (Recommendation 1) — Budgets reset on actual pay dates. Bi-monthly users (15th & 30th) get period start of 15th; all others keep 1st-of-month. Affects budget screen, FHS adherence, home alerts, add-expense bar.
  - New: `lib/services/budget_period_util.dart` — `budgetPeriodStart(now, incomeFreq)`
  - `score_service.dart` — FHS comp3 scoped to payday period; `incomeFrequency` threaded through all call sites
- **Quick Stats "This Month at a Glance" home card** — total spent, avg/day, top category, days logged
- **Expense logging streak badge** — 🔥 consecutive-day logging streak on home screen
- **Home screen section headers** — "YOUR FINANCES", "QUICK ACTIONS", "GOALS & TRACKING" between card groups

### Changed
- WhatsNew screen updated to v3.3.0 | kAppVersion → 3.3.0
- Version: 3.2.5+116 → 3.3.0+117 | `flutter analyze`: 0 errors

---

## [3.2.4] - 2026-11-16

### Fixed (Critical — Defense Day Hotfixes)
- **AI auto mode immediate fallback** — `autoFallback()` now switches provider on first failure instead of silently retrying 3×35s = 105s wasted
- **Firebase short cache on cold start** — `minimumFetchInterval` drops to 5 min on first open (was 1hr), so OpenRouter key loads immediately
- **Empty-key provider skip** — Auto mode now detects and skips providers with no key, jumping straight to next available (Groq always has hardcoded key)
- **OpenRouter HTTP headers** — Added required `HTTP-Referer` and `X-Title: SmartSpend` headers, fixing HTTP 400 errors from OpenRouter
- **Context preserved on fallback** — Confirmed `_history` is static and survives provider switches; chat context no longer lost on fallback
- **Same fixes applied to llm_service.dart** — OpenRouter headers and fallback logic consistent across both AI services
- **kAppVersion updated to 3.2.4** — Debug log now shows correct version
- **WhatsNew screen updated** — Shows OpenRouter, AI fallback fix, Gov Contributions as top features; new prefKey so existing users see update once

### Technical
- Modified: `lib/services/app_config.dart`, `lib/services/ai_chat_service.dart`, `lib/services/llm_service.dart`, `lib/services/debug_service.dart`, `lib/screens/whats_new_screen.dart`
- `flutter analyze` on all modified files: 0 errors
- Version bump from 3.2.3+114 to 3.2.4+115

---

## [3.2.3] - 2026-11-16

### Fixed
- **CRITICAL:** AI timeout fallback - When all 3 retries timeout, now properly triggers provider fallback instead of hard failure
- Improves resilience when OpenRouter/primary provider is slow or unreachable
- Ensures Auto mode falls back through all 10 providers even on network timeouts

### Technical
- Modified: `lib/services/ai_chat_service.dart` - Added autoFallback() call in timeout exception handler
- Fixes "All AI providers timed out" error when first provider is unresponsive

### Context
- Hotfix for Final Defense day - ensures AI always works even if OpenRouter is slow
- Version bump from 3.2.2+113 to 3.2.3+114

---

## [3.2.2] - 2024-11-16

### Added
- **OpenRouter AI Gateway Integration** — Multi-provider AI architecture
  - Access to 100+ AI models through unified OpenRouter gateway
  - Default model: `google/gemini-flash-1.5` (optimal balance for all features)
  - Auto mode now prioritizes OpenRouter for intelligent task-based routing
  - 10-provider fallback chain ensures 24/7 AI uptime
  - $100 API credit available (expires May 14, 2027)
  - New provider option in Settings → AI: "🌐 OpenRouter Gateway"

### Changed
- Auto mode routing updated to prioritize OpenRouter when available
- AI provider description: "Smart routing — OpenRouter for best balance"
- Version bump from 3.2.1+112 to 3.2.2+113

### Technical
- Modified: `lib/services/app_config.dart` (+160 lines)
- OpenRouter API key stored in Firebase Remote Config (not in code)
- Compatible with all existing AI features (chat, advice, expense logging)
- Uses OpenAI-compatible API format (Bearer token authentication)
- Automatic failover on rate limits/errors to backup providers

### Context
- Enhances AI reliability and resilience
- Multi-provider architecture for production readiness
- Defense-ready implementation (Final Defense: November 16, 2026 at 3:00 PM)

---

## [3.2.0] - 2024-11-15

### Added
- **Government Contributions Tracker** — Filipino-specific feature for tracking mandatory government contributions
  - SSS (Social Security System) contribution tracking with year-to-date totals
  - PhilHealth (Philippine Health Insurance) contribution tracking
  - Pag-IBIG (Home Development Mutual Fund) contribution tracking
  - Three new expense categories: SSS, PhilHealth, Pag-IBIG (auto-available in all expense logging flows)
  - Dashboard widget showing total government expenses YTD (auto-hides when no contributions logged)
  - Full-featured Government Contributions screen (448 lines) with year selector
  - Simple SSS pension estimator calculator
  - Direct portal links to official government websites (sss.gov.ph, philhealth.gov.ph, pagibigfund.gov.ph)
  - Integrated into Tools hub under Quick Access on Home screen

### Fixed
- AI model selector bottom sheet scrolling overflow on small screens (<5.5")
- Layout improvements for accessibility on compact displays

### Changed
- Version bump from 3.1.2+110 to 3.2.0+111

### Technical
- New screen: `lib/screens/gov_contributions_screen.dart` (448 lines)
- Modified: `lib/screens/home_screen.dart` (158 line addition), `lib/services/category_service.dart` (+3 categories)
- Code analysis: `flutter analyze` clean (info-level lints only)
- Build output: Release APK 119.8 MB
- Build type: ProGuard/R8 enabled, tree-shaking applied (MaterialIcons reduced 97.8%)

### Context
- Addresses thesis recommendation F11 (Filipino-specific financial features)
- Defense-ready build with accessibility improvements
- Post-defense release (defense date: November 16, 2026)

---

## [3.1.2] - November 2026
### UX Polish + Final Capstone Release
- **Peso home ring** — colored tier ring (green/orange/red) around Peso on Home screen FHS card
- **clearSnackBars** — prevents snackbar pile-up on app startup
- **Setup CTA** — nudge card for new users without income set up
- **Quick input bar** — emerald border, Peso 24px, updated hint text
- **Weekly notification fix** — corrected \/\ string interpolation
- **FHS tier change announcements** — Peso reacts when score crosses tier boundaries
- **Streak milestone celebrations** — 7/14/21/30-day logging streak milestones

## [3.1.1] - October 2026
### Peso Gestures + AI Transaction Save Fix
- **AI transaction save bug fixed** — actions=0 in debug log; extended actionTagRegex to accept bullet format
- **Peso double-tap** — surprised mood + random Taglish voice line
- **Peso long-press** — context-aware tip bottom sheet for current screen
- **Idle speech timer** — winking reaction after 8 seconds (throttled 1/hour)
- **Website factual corrections** — FHS pillars, license, GCash number removed

## [3.1.0] - October 2026
### Peso Behavior Update
- FHS tier change detection with Peso Taglish snackbar reactions
- Expense logging streak milestones (7/14/21/30-day celebrations)
- Notification tap reaction (SA-6) — deep link to relevant screen
- Session-gated AI tips (SA-3) — contextual tips per screen, once per session

## [3.0.x] - September–October 2026
### Peso Companion System
- Peso on 45 screens with 12 moods
- 36 achievement badges
- Daily quests system
- PesoVoiceService (31 contexts)
- Paluwagan tracker
- Insurance/SSS/PhilHealth/Pag-IBIG tracker
- PH Banks comparison guide
- App lock (PIN + biometric)
- Local AI mode (Ollama/LM Studio/Jan)
- In-app feedback

## [2.9.x] - August–September 2026
### Core Feature Development
- Batch screenshot import (40+ platforms)
- Financial Health Score (FHS) dual-mode
- Multi-provider AI chain (6+ providers)
- RA 10173 PII redaction
- Firebase sync + Remote Config
