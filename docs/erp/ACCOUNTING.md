# Accounting architecture (Phase 3)

Status: **Phase 3B built locally (2026-12-28), awaiting owner approval.** The design below (Phase 3A)
was conditionally approved by the owner on 2026-12-28; section 13 records what was built and how the
owner's decisions were applied. Nothing is live: no production migration, and the ledger stays
switched off until a legal entity has verified details and a cutoff date (section 13.2).
Chart of accounts: [CHART_OF_ACCOUNTS.md](CHART_OF_ACCOUNTS.md) · rules:
[FINANCIAL_POSTING_RULES.md](FINANCIAL_POSTING_RULES.md) · reconciliation:
[RECONCILIATION.md](RECONCILIATION.md) · recovery: [EMERGENCY_RECOVERY.md](EMERGENCY_RECOVERY.md).

Last updated: 2026-12-28 (branch `erp/phase-3-central-finance`).

## 1. Goals and limits

- Double-entry ledger in integer halalas, one ledger **per legal entity**, with business and branch
  as dimensions on every line. Debits equal credits for every entry, enforced by the database.
- Every restaurant money event (and later catering and laundry) produces its journal entry through
  one shared posting service, atomically with the event, exactly once.
- Posted entries are never edited or deleted. Corrections are reversals or adjusting entries.
- Operational tables (`orders`, `payments`, `refunds`, `shifts`, `expenses`, `purchases`, ...) stay
  the source of truth for operations and are never rewritten. The ledger is **added beside them**.
- The ledger does not invent anything: no legal entity, VAT number, opening balance, historical cost,
  salary rule, investor percentage or price. Where a fact is missing, the posting waits (visible
  "blocked" state) or the report says "not configured".
- This system is not represented as ZATCA-certified. E-invoicing (Fatoora Phase 2) integration is a
  separate, explicitly approved project (section 11).

## 2. Terms used everywhere (screens, reports, documents)

| Term | Meaning | Source today | Source after Phase 3B |
| --- | --- | --- | --- |
| **Gross sales (incl. VAT)** | Menu value of completed sales before discounts, VAT included | `orders.subtotal_halalas` | same |
| **Sales after discounts (incl. VAT)** | What the customer was charged | `orders.total_halalas` | same |
| **VAT (output)** | VAT contained in sales after discounts, at the rate stored on each order | `orders.vat_amount_halalas` | account 2310 |
| **Refunds** | Approved refunds, counted on their approval day, split into VAT and net | `refunds` (approved) | revenue reversal lines |
| **Net sales (excl. VAT, after refunds)** | Sales after discounts − VAT − net part of refunds | finance reports | revenue accounts 4xxx |
| **Cash received** | Money that actually came in (all methods), on its business date; deposits included | `payments` direction `in` | cash/clearing debits |
| **Customer deposits** | Money received for group orders not yet completed — a liability, not revenue | `group_orders` paid but not completed | account 2410 |
| **Preliminary operational estimate** | Net sales − recorded expenses. No purchases/COGS, salaries or accruals. | today's dashboard | kept, labelled preliminary |
| **Accounting profit** | Revenue − all expenses from the ledger, for a **closed and reconciled** period | not available | income statement, closed periods only |

Screens show a badge on every figure: **Preliminary** (from operations, or an open period) or
**Reconciled** (from a closed period whose reconciliations are complete). Phase 3A added the badge;
today everything is Preliminary.

## 3. Data model (Phase 3B)

All tables in `public`, RLS on, no grants to `anon`, writes only through SECURITY DEFINER functions.

```
legal_entities 1─* ledger_accounts            (chart per legal entity, from a group template)
legal_entities 1─* accounting_periods          (monthly; open → closing → closed)
legal_entities 1─* journal_entries 1─* journal_lines *─1 ledger_accounts
                                     journal_lines → business_id, branch_id, counterparty, tax_code
posting_events (outbox: one row per source event; status pending|posted|failed|blocked|skipped)
account_mappings (legal entity + business + mapping key → account)   e.g. 'cash.drawer' → 1110
tax_codes (per legal entity: code, rate basis points, effective dates, VAT return box)
expense_categories → account mapping;  expense approvals
payment_accounts (cash drawer, safe, bank accounts, terminal clearing per provider/method)
reconciliations, reconciliation_items, bank_statement_imports, bank_statement_lines
customers / suppliers balances = views over journal lines with a counterparty (no separate totals)
investor_agreements, distribution_proposals (Phase 3B tables; values entered by the owner only)
```

### Key columns and rules

- `journal_entries`: `legal_entity_id`, `business_id`, `entry_number` (per legal entity and year,
  e.g. `JE-2027-000001`, gap-free, assigned by the database), `entry_date` (Riyadh business date),
  `period_id`, `source_type`, `source_id`, `source_event`, `idempotency_key` (unique),
  `description`, `status` (`posted` only; drafts live in `journal_drafts`), `reverses_entry_id`,
  `created_by`, `approved_by`, `created_at`. Stamped by `stamp_audit_identity`.
- `journal_lines`: `entry_id`, `line_no`, `account_id`, `debit_halalas`, `credit_halalas` (one
  positive, the other zero), `business_id`, `branch_id`, `counterparty_type/id`, `tax_code`, `memo`.
  Composite FK `(entry_id, legal_entity_id)` and `(account_id, legal_entity_id)` so a line cannot
  use another entity's account.
- A deferred constraint trigger refuses an entry whose debits ≠ credits or which has fewer than two
  lines. Update and delete on entries and lines are refused for everyone (trigger), including the
  service role path inside functions.
- Posting into a period that is not `open` is refused. Late items post into the current open period
  with a reference to the original date.

### Idempotency

`idempotency_key = source_type || ':' || source_id || ':' || source_event`, for example
`order:<uuid>:sale`, `refund:<uuid>:approved`, `group_order:<uuid>:completed`. A unique index makes a
second attempt return the existing entry instead of posting twice. Manual journals use the client's
idempotency key, as the restaurant functions already do.

## 4. Posting service (shared by Restaurant, Catering, Laundry)

```
source function (finalize_sale, record_group_payment, approve_refund, close_shift, ...)
   └─ in the same transaction: insert posting_events(source, event, business, date)  ← atomic
        └─ ledger_post_event(event_id)   (same transaction, inside a savepoint)
              ├─ rule = ledger_rule_<source>_<event>(source_id) → balanced lines (by mapping keys)
              ├─ resolve legal entity (business.legal_entity_id) and accounts (account_mappings)
              ├─ check period open, balance, idempotency
              └─ insert journal entry + lines; event.status = 'posted'
           on any error: roll back to the savepoint, event.status = 'failed' or 'blocked', last_error
```

- **Atomic with the source**: the event row is written in the same transaction as the sale, payment
  or refund. If the sale commits, the event exists; if the sale fails, neither exists.
- **Never blocks a sale**: an accounting problem (for example, the restaurant has no legal entity yet,
  or an account mapping is missing) does not stop the cashier. The event stays `blocked`/`failed`.
- **Visible and recoverable**: the Finance workspace lists failed and blocked events with the reason;
  `ledger_retry_events()` (permission `finance.journal.post`) re-runs them once the cause is fixed.
  A daily check reports any source row without a posted event (RECONCILIATION.md §2).
- **Reusable**: Catering and Laundry add their own `ledger_rule_*` functions and mapping keys; the
  outbox, posting, idempotency, period and balance checks are shared.
- Rules use **mapping keys**, never hard-coded account codes, so an accountant can point
  `sales.food` at a different account per legal entity without code changes.

## 5. Legal entities and VAT

- Each business points to one legal entity (`businesses.legal_entity_id`, Phase 2). Today none is
  configured, so nothing is assumed: while a business has no legal entity, its events are `blocked`
  with "Legal entity not configured" and every report says so.
- VAT registration, VAT number, VAT return period and tax codes are stored **per legal entity** and
  entered by the owner/accountant. The current sales VAT is taken from each order's stored
  `vat_rate_basis_points`, never from a constant in code.
- If businesses share one legal entity, they share its ledger and VAT return, separated by the
  business dimension. If they are different entities, money one pays for another is recorded with
  **due to / due from** accounts (intercompany), never by mixing ledgers.

## 6. Periods and closing

- Monthly periods per legal entity, created ahead by the system. States: `open` → `closing`
  (only adjusting entries, by `finance.adjustment.approve`) → `closed` (`finance.period.close`, MFA
  when required). Reopening needs `finance.period.close` plus a reason, and is logged.
- Close checklist (enforced, not just shown): no `pending`/`failed`/`blocked` posting events in the
  period; all shifts reviewed; daily cash closings done; electronic settlements matched or explained;
  bank reconciliation done; refunds awaiting payout listed; VAT report generated.
- Only closed periods show figures labelled **Reconciled** and **Accounting profit**.

## 7. Approvals (maker–checker)

| Action | Maker | Checker | Rule |
| --- | --- | --- | --- |
| Expense (non-drawer) | `finance.expense.record` | `finance.expense.approve` | posts on approval; checker ≠ maker |
| Cash expense from a drawer | cashier/owner via shift (existing) | `finance.expense.approve` afterwards | posts immediately (cash already left); rejection → adjusting entry to "expenses under review" |
| Manual journal | `finance.journal.post` | `finance.adjustment.approve` | draft until approved; checker ≠ maker |
| Reversal of an automatic entry | `finance.journal.post` | `finance.adjustment.approve` | only by reversing entry + reason |
| Period close / reopen | — | `finance.period.close` | checklist must pass |
| Refund | `restaurant.refund.request` | `restaurant.refund.approve` | existing Phase 1B flow, unchanged |
| Profit distribution | `finance.investor.manage` proposes | `finance.distribution.approve` | from a closed period; payment recorded separately; never automatic |

## 8. Subledgers

- **Receivables**: unpaid balances of completed group orders (and later catering invoices). A
  customer balance is the sum of its receivable lines; deposits sit in 2410 until completion.
- **Payables**: purchases on credit (2110) by supplier; supplier payments reduce them. The existing
  `supplier_balances()` remains as an operational view and is compared with the ledger.
- **Inventory**: purchases are stock (1310), never expenses. COGS method: section 8.1.

### 8.1 Inventory and cost of goods sold — proposal

- **Recommended for Phase 3B: periodic weighted-average cost.** Purchases debit inventory at their
  ex-VAT cost. At each month end, after a stock count, COGS = opening inventory + purchases −
  closing inventory, with closing quantities valued at the weighted average purchase cost of the
  period. One adjusting entry per business per month (Dr 5110 COGS, Cr 1310 Inventory).
- Why: recipes and stock movements exist, but their accuracy (yields, waste, staff meals) has not
  been verified, so a perpetual per-sale COGS would show figures the restaurant cannot yet support.
- Phase 4 (kitchen production) can move to **perpetual weighted average** per item once recipes and
  waste recording are confirmed.
- Items with no purchase history have **no cost** until a purchase or an owner-confirmed count value
  exists; they are listed in the missing-information report, never given an invented cost.

### 8.2 Salaries

- Payroll is recorded per business as an approved journal (Dr 6110 Salaries, Cr 2210 Salaries
  payable), and paid by Dr 2210 Cr bank/cash. Salary amounts come only from the owner/accountant.
- Staff shared between businesses are allocated **only by an approved allocation rule** (percentages
  entered and approved by the owner, with effective dates). Without a rule, the cost stays in the
  business that paid it. Allocation is a separate journal so it can be reviewed and reversed.

### 8.3 Investors

- `investor_agreements` per business: party, document reference, profit-share basis (basis points),
  calculation base (for example accounting profit of closed periods), effective dates — all entered
  by someone with `finance.investor.manage`. Nothing is pre-filled.
- A distribution proposal is calculated only from **closed** periods, shows its working, and needs
  `finance.distribution.approve`. Approval creates a payable (2510), not a payment. Payment is a
  separate recorded transaction. No automatic payouts.
- Investors see only `finance.summary` of their own business (Phase 3A made the role per-business).

## 9. Historical migration strategy

Goal: start the ledger at a clean **cutoff date** with accountant-verified opening balances, and
prove that operational history and the ledger agree, without rewriting any historical record.

1. **Inventory of history** (read-only script, Phase 3C): per table and month — row counts, halala
   totals, earliest/latest dates, orders by number range (`S-0001…`, `U-0001…`), payments by method
   and kind, refunds by status/settlement status (including `legacy`), group orders by status and
   payment status (including `legacy_paid_halalas`), expenses by category, purchases and supplier
   payments, shifts by status.
2. **Cutoff date** (owner + accountant decide): recommended the first day of a month, after Phase 3B
   has been reviewed on staging. Everything from the cutoff is posted by the same rules as live
   events; nothing before it is posted line by line.
3. **Opening balances** at the cutoff, per legal entity, entered from figures the accountant
   verifies — counted cash in drawers and safe, bank statement balances, terminal amounts not yet
   settled, supplier statements, customer deposits for open group orders (computed from
   `group_orders`, then confirmed), inventory count × confirmed cost, VAT payable from the last
   return, any loans or investor balances from documents. One approved opening entry per entity
   against 3900 *Opening balance equity*. The system never derives an opening balance on its own.
4. **Backfill between cutoff and go-live** (only if the cutoff is earlier than go-live): run the
   posting rules over that window, first as a **dry run** that writes to a scratch schema and
   produces the reconciliation report; then for real only after owner and accountant approval.
5. **Mapping table**: each historical record type → rule → accounts, reviewed by the accountant
   (FINANCIAL_POSTING_RULES.md §3 is the proposal).
6. **Duplicate checks**: one posting event per source + event (unique key); payments with the same
   idempotency key, the same order paid twice, refunds above paid amounts, settlement reports entered
   twice for the same terminal and date — listed for review, never silently merged.
7. **Missing-information report**: business without legal entity; orders without stored VAT rate;
   sales before Phase 1B without `payments` rows; group orders with `legacy_paid_halalas` and no
   payment rows; refunds with `legacy` settlement; expenses without category mapping; purchases
   without supplier invoice reference; inventory items without cost; terminals without provider.
8. **Reconciliation report** (must be zero differences, or each difference explained and approved):
   per day and business — sales after discounts, VAT, refunds, cash received by method, deposits —
   operational totals vs ledger totals; trial balance balances; customer deposits = open group orders.
9. **Dry runs use synthetic data only** (local/staging). A production backfill needs: backup,
   staging rehearsal, the reports above reviewed by the owner and the accountant, and the owner's
   separate written approval. Original fields, identifiers and row counts are checked before and after
   with `scripts/db/test-migration-preserves-data.sh` and the `verify-*.sql` scripts.

## 10. Permission model for finance

| Permission | Allows | Sensitive (MFA when required) |
| --- | --- | --- |
| `finance.summary` | Totals for the business (no transactions) | no |
| `finance.reports` | Full financial reports and exports for the business | no |
| `finance.consolidated` | Group-wide consolidated view | no |
| `finance.expense.record` | Record/submit expenses | no |
| `finance.expense.approve` | Approve or reject expenses | yes |
| `finance.journal.post` | Draft manual journals, retry failed postings | yes |
| `finance.adjustment.approve` | Approve manual journals, reversals and closing adjustments | yes |
| `finance.payment.reconcile` | Settlement reports, statement imports, matching | no |
| `finance.period.close` | Close and reopen periods | yes |
| `finance.investor.manage` | Investor agreements, distribution proposals, appoint investors | yes |
| `finance.distribution.approve` | Approve profit distributions | yes |

Every finance function and policy checks the permission **for the business of the row** (and for
the legal entity: a ledger line is visible only with the permission in that line's business).
Consolidated views need `finance.consolidated`. Exports and PDFs are produced from the same
permission-checked functions. Default holders: Group Owner (all); Group/Business Accountant (record,
journal drafts, reconcile, reports); Restaurant Owner (record, approve expenses, reconcile, reports).
Accountants do not approve their own work, close periods or approve distributions unless the owner
grants that explicitly. Matrix: [AUTHORIZATION.md](AUTHORIZATION.md).

## 11. VAT and ZATCA — facts checked 2026-12-20 (to be confirmed by the accountant)

- Standard VAT rate 15% (since 1 July 2020); mandatory registration above SAR 375,000 taxable
  supplies a year, voluntary above SAR 187,500.
  Sources: [ZATCA retail sector guideline](https://zatca.gov.sa/en/HelpCenter/guidelines/Documents/Guideline-For-Retail-Sector-under-VAT-Provisions.pdf),
  [PwC tax summary](https://taxsummaries.pwc.com/saudi-arabia/corporate/other-taxes).
- E-invoicing Phase 2 (integration with ZATCA's Fatoora platform) is rolled out in waves. The 25th
  wave covers taxpayers whose VAT-subject revenue exceeded SAR 187,500 in 2022, 2023, 2024 or 2025,
  with a deadline of **1 February 2027**.
  Sources: [ZATCA wave 25 notice](https://zatca.gov.sa/en/MediaCenter/News/Pages/Wave25-E-invoicing.aspx),
  [EY alert](https://www.ey.com/en_gl/technical/tax-alerts/saudi-arabia-announces-25th-wave-of-phase-2-e-invoicing-integration).
  **The owner and accountant must check whether each Kak Yah legal entity has been notified by ZATCA**;
  that decides whether certified e-invoicing integration is urgent. The current receipts are not
  certified Phase 2 e-invoices and this system makes no compliance claim.
- Time of supply: under the VAT implementing regulations, a payment received **before** the supply
  can create the VAT obligation for that amount at the time of payment. The current app recognises
  group-order VAT at completion. The accountant must confirm the treatment of group-order deposits;
  the posting rules include both options (FINANCIAL_POSTING_RULES.md, rule G1).
  Sources: [VAT implementing regulations (ZATCA)](https://zatca.gov.sa/en/RulesRegulations/Taxes/Documents/Implmenting%20Regulations%20of%20the%20VAT%20Law_EN.pdf),
  [Deloitte on time of supply](https://www2.deloitte.com/jo/en/pages/tax/articles/vat-time-of-supply-rules-has-been-updated-ksa.html).

## 12. Decisions taken for Phase 3B (owner, 2026-12-28) — original list

1. Approve this architecture (one ledger per legal entity, business as a dimension, outbox posting).
2. Legal entities: which entities exist, which business belongs to which, VAT numbers (entered by
   the owner, not by Claude). Until then postings stay blocked; local tests use synthetic entities.
3. Chart of accounts: accept, rename or renumber the proposal.
4. Group-order deposits: VAT at receipt of deposit, or at completion (accountant).
5. COGS: periodic weighted average for 3B (recommended), or another method.
6. Drawer cash expenses: post immediately and approve afterwards (recommended), or require approval
   before the cash leaves.
7. Cutoff date and who provides opening balances.
8. Which accountant(s) get which finance permissions; whether an accountant may approve adjustments.

Owner answers (2026-12-28): 1 approved; 2 configurable, verified details before activation; 3 provisional,
accountant to review; 4 Saudi tax-point rules, not deferred to completion (implemented as VAT at
receipt, accountant to confirm); 5 periodic weighted average; 6 record immediately, approve after,
configurable limits and evidence; 7 cutoff configurable, opening balances from owner + accountant;
8 granular, assignments later.

## 13. What Phase 3B built (local, synthetic data only)

### 13.1 Components

| Part | Where | Notes |
| --- | --- | --- |
| Chart template, per-entity accounts, mapping keys | `account_templates`, `ledger_accounts`, `account_mappings` | Copied for each new legal entity; per-business overrides |
| Journal | `journal_entries`, `journal_lines` | Balanced (deferred trigger), immutable (update/delete/truncate refused), numbered `JE-YYYY-000001` per entity and year |
| Posting queue (outbox) | `posting_events` | Captured by triggers on orders, payments, refunds, group orders, shifts, cash movements, expenses, purchases, supplier payments, settlements, bank deposits; processed at commit; errors never block the sale |
| Manual journals | `journal_drafts` → `ledger_approve_journal` | Kinds manual, adjustment, opening, reversal, cogs; preparer ≠ approver |
| Periods | `accounting_periods`, `period_reopen_requests` | Monthly per entity; close checklist; reopen needs a second person |
| Expenses | `record_market_expense`, `decide_expense`, `finance_settings` | Drawer expense posts at once, approval after; per-business limits and receipt rule |
| Cash | `record_cash_transfer`, `record_bank_deposit` | Drawer ↔ safe ↔ bank; never revenue or expense |
| Security deposits | `record_security_deposit`, `return_security_deposit` | Separate liability 2440, never mixed with advances 2410 |
| Reports | `ledger_trial_balance`, `ledger_profit_and_loss`, `ledger_balance_sheet`, `ledger_cash_flow`, `ledger_subledger`, `ledger_vat_working`, `ledger_inventory_valuation` | Filter by entity, business, branch; drill-down via `ledger_account_lines`, `ledger_entry_detail` |
| Reconciliation | `ledger_clearing_report`, `finance_daily_cash`, `finance_import_statement`, `finance_match_statement_line`, `ledger_reconcile_account` | Bank, Hala, mada, Visa: manual CSV import, file hash refuses duplicates |
| Investors | `investor_agreements`, `distribution_proposals` | Per business, no built-in terms; distribution only from a closed period, approved by a second person |
| Exports | `ledger_log_export` | Every CSV/print is written to `audit_logs` before the file is offered; CSV cells neutralise formulas |

### 13.2 Activation (switched off by default)

Nothing posts until **both** `businesses.legal_entity_id` is set and the entity has
`ledger_start_date` (the cutoff). Events before the cutoff are marked `skipped`; events with a missing
mapping or entity are `blocked` and listed for retry. Activating in production is an owner decision
with verified entity details; it is **not** part of Phase 3B.

**Phase 3C:** a third condition, `legal_entities.ledger_active`, must also be true. While it is false,
automatic events wait as `blocked` ("Live posting is not activated") and are posted when the ledger is
switched on; nothing is lost. Switching on (`/finance/setup`): the checklist (legal names, CR, VAT status
and number, return period, linked businesses, cutoff, opening balances posted for every business, cash
limits, an accountant other than the group owner, MFA required) must be complete; an accountant with
`finance.adjustment.approve` verifies; a **different** person with `group.businesses` and an authenticator
activates. Activation queues every record since the cutoff (`ledger_enqueue_history`) and retries waiting
events.

### 13.3 VAT at the tax point (decision 4)

Each advance on a group/catering order posts its VAT when received:
VAT = round(amount × rate / (10000 + rate)). Completion posts only the remaining VAT
(order VAT − VAT already posted), so VAT is never counted twice. Refunds of an advance reverse the
VAT in proportion; cumulative refunds are capped at what was paid. Test: 50,000 + 20,000 advances on a
120,000 order post 6,522 + 2,609 and completion posts 6,521; total 15,652 = the order's VAT.

### 13.4 Inventory (decision 5)

Purchases go to inventory 1310 (never to expense). At month end `ledger_propose_cogs` prepares a COGS
draft from the counted closing stock valued at the period's weighted average cost: COGS = opening +
purchases − closing. The draft is approved by a second person. Recipe costing is Phase 4.

### 13.5 Management view, not consolidation

The combined view across entities is labelled "Combined management view — not consolidated
financial statements". No eliminations are made.

## 14. Phase 3C additions (local, synthetic data only)

| Area | What | Function / table |
| --- | --- | --- |
| Close vs posting race | Posting holds the period row `FOR SHARE`; closing takes `FOR UPDATE`; a late posting after a close goes to the open month with its original date | `ledger_period_for`; `npm run test:concurrency` |
| Migration window | Every expense of the window is posted (drawer → `recorded`, approved → `approved`, pre-workflow → `legacy`); the cutoff report lists anything not queued and the period checklist has `history_complete` | `ledger_enqueue_history`, `ledger_cutoff_report` |
| Opening balances | Workbook of evidenced items (cash, bank, unsettled card sales, customer advances with VAT already declared, customer debts, supplier balances, stock, equipment, VAT, owner capital, owner loans); the difference goes to 3900 for the accountant to review; one opening journal, approved by a second person | `opening_balance_items`, `ledger_opening_*` |
| Owner transactions | Capital, drawings, reimbursements, loans from / repayments to owners and other payments, from the safe or bank only, recorded by one person and approved by another; drawer cash can no longer go to owners | `owner_transactions`, `record_owner_transaction`, `decide_owner_transaction` |
| Supplier credit notes | Reduce payables, stock and input VAT; never more than the purchase or its VAT | `supplier_credit_notes` |
| Drawer purchases | Paying a supplier from the open shift credits the drawer and lowers the shift's expected cash; drawer limit applies | `pay_supplier_from_drawer` |
| Explained differences | Reconciliation items with system evidence only (unsettled card payments, unmatched ledger lines, a submitted correcting journal); what remains is unexplained and blocks the close | `ledger_reconcile_account_items`, `reconciliation_items` |
| Zero-cost stock | Listed as `zero_cost` for review (like `no_cost_basis`) instead of silently valued at 0 | `ledger_inventory_valuation` |

Never: clearing accounts forced to zero by invented entries, opening balances without evidence, or an
explanation accepted as a substitute for evidence (a written explanation is kept, but the difference
still counts as unexplained).
