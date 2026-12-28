# Reconciliation (Phase 3B, implemented)

Status: **implemented in Phase 3B (local only): Finance → Reconciliation.** Statement import accepts a
simple CSV (date, description, amount in SAR, reference) per source (bank, Hala, mada, Visa, other); the same
file (SHA-256) cannot be imported twice; matches are suggested, confirmed by a person, and can be ignored with
a reason. A period cannot close while clearing accounts or statement lines are unreconciled. Hala and terminal reconciliation stays
**manual** first, as the owner decided. Nothing here connects to a payment provider's API, and no
provider file format is assumed until the owner shares a real sample.

A figure is shown as **Reconciled** only when every check below for its period is complete;
otherwise it is **Preliminary** (badge added in Phase 3A).

## 1. What is reconciled, and against what

| # | Check | Compares | Frequency | Permission |
| --- | --- | --- | --- | --- |
| 1 | Posting completeness | every source row (sale, payment, refund, group order event, shift, expense, purchase, supplier payment, settlement) ↔ exactly one posted entry | daily, automatic | finance.journal.post to fix |
| 2 | Operations ↔ ledger | daily operational totals ↔ ledger totals per business and date | daily, automatic | finance.reports |
| 3 | Drawer cash | counted cash ↔ expected cash per shift (existing close/review) | each shift | restaurant.shift.close / .review |
| 4 | Daily cash closing | sum of shifts' counted cash ↔ cash moved to the safe ↔ bank deposit slips | daily | finance.payment.reconcile |
| 5 | Electronic payments | payments by method/terminal/date ↔ settlement reports (manual) ↔ bank statement | daily / per settlement | finance.payment.reconcile |
| 6 | Bank | ledger bank account ↔ bank statement lines (imported or entered) | monthly at least | finance.payment.reconcile |
| 7 | Customer deposits | account 2410 ↔ open (not completed, not cancelled) group orders' received money | monthly | finance.reports |
| 8 | Receivables / payables | 1230 ↔ customer balances; 2110 ↔ `supplier_balances()` and supplier statements | monthly | finance.reports |
| 9 | VAT | 2310 / 1410 ↔ VAT report from source documents, per legal entity | per VAT period | finance.reports |
| 10 | Inventory | 1310 ↔ stock count × weighted average cost | monthly | finance.adjustment.approve |

## 2. Posting completeness and operations ↔ ledger (automatic)

- A view lists source rows with no `posted` event, and events in `failed`/`blocked` with the reason.
  Period close is refused while the list is not empty (ACCOUNTING.md §6).
- Per business date and business, the report compares (exact halalas, difference must be 0):
  sales after discounts; output VAT; refunds approved (amount, VAT); cash received by method;
  deposits received; refunds paid out by method; expenses by category; purchases; supplier payments.
- `daily_summaries` is only a cache; it is compared with both sides and differences are reported,
  never used as a source.

## 3. Electronic payments and terminal clearing (manual first)

1. Card/mada/Apple Pay/Hala sales debit a **clearing account** per method (chart 1210–1213).
2. When the acquirer or Hala pays out, the person with `finance.payment.reconcile` enters a
   settlement report (existing screen): business date, method, terminal, gross, refunds, fees, net,
   reference, settlement date. This posts T1 (FINANCIAL_POSTING_RULES.md).
3. Matching: system totals for that date/method/terminal ↔ reported gross. Result per line:
   **matched**, **difference** (amount shown, note required), or **missing report**.
4. The clearing account balance at any date = sales not yet settled + unexplained differences.
   An ageing list (1–3 days, 4–7, over 7) shows what is outstanding.
5. Bank statement: the settlement's net amount ↔ the bank line. Matched lines are linked.

### Statement import structure (Phase 3B, no provider format assumed)

```
bank_statement_imports  (id, business_id, legal_entity_id, source: bank|terminal|hala, account,
                         file name, file sha256, period from/to, row count, imported_by, status)
bank_statement_lines    (id, import_id, line_no, value_date, description, reference,
                         amount_halalas (+ in / − out), balance_halalas?, raw jsonb,
                         match_status: unmatched|matched|ignored, matched_to (settlement/payment/entry),
                         matched_by, matched_at, note)
column_mappings         (per source: which CSV column is date/amount/reference, date format, sign)
```

- CSV upload into the private `receipts`-style bucket (`finance-imports`, private, RLS per business).
- The same file (same sha256) cannot be imported twice; overlapping periods are warned.
- Raw rows are kept unchanged (`raw`) for audit. Matching suggestions (same amount ±0, date ±2 days,
  reference contains terminal id) are **suggestions**; a person confirms each match.
- Once the owner shares one real (anonymised) statement per provider, a column mapping is added for it.

**Phase 3C (built):** the import screen asks which column holds each value (date, description, reference,
signed amount or money-in/money-out, and for card reports gross, fee and sale date) and which date format
the file uses; the choice is remembered per source. No Hala, mada or bank layout is assumed. Before importing
it lists: unreadable dates or amounts (block the import), duplicate rows in the file, settlements dated
before the sale, gross − fee ≠ net, partial settlements of one reference, and reversals. The same file cannot
be imported twice. Code: `src/utils/statementImport.ts` (unit-tested with synthetic files). Waiting for the
owner's anonymised Hala daily settlement report and bank statement sample to confirm the mapping on real
files.

## 4. Daily cash closing (centralised, built on shifts)

Per business and business date:

| Line | Source |
| --- | --- |
| Opening floats taken from the safe | shifts opened that day |
| Cash sales, cash group payments, cash in | `payments` / `cash_movements` |
| Cash refunds paid, cash expenses, cash out | `payments` out / `expenses` / `cash_movements` |
| Expected cash per shift / counted / difference | `shifts` (existing close) |
| Shifts not yet reviewed | `shifts.status = 'closed'` |
| Cash moved to the safe | C3 entries |
| Bank deposit (amount, slip reference, who) | new, entered by `finance.payment.reconcile` |
| Safe balance at end of day | ledger 1120 |

The day is **closed** when all its shifts are reviewed and the deposit (or the decision to keep
the cash in the safe) is recorded. A closed day cannot get new cash entries; late items go to the
next open day with a reference.

## 5. Independently calculated example (synthetic)

One day, restaurant, one shift, using the examples of FINANCIAL_POSTING_RULES.md:

| Item | Operations | Ledger | Difference |
| --- | ---: | ---: | ---: |
| Sales after discounts (S1 + S2) | 2,300 + 4,500 = 6,800 | 4110 credits 5,913 + 2310 credits 887 = 6,800 | 0 |
| Output VAT, sales | 300 + 587 = 887 | 887 | 0 |
| Refund approved (R1) | 500 (VAT 65) | 4110 debit 435 + 2310 debit 65 = 500 | 0 |
| Net sales ex-VAT after refunds | 6,800 − 887 − 435 = 5,478 | 5,913 − 435 = 5,478 | 0 |
| Cash received | 2,300 + 1,500 = 3,800 | 1110 sale debits 3,800 | 0 |
| mada received | 3,000 | 1210 debit 3,000 | 0 |
| mada settled next day | report: gross 3,000, fee 24, net 2,976 | 1210 credit 3,000; bank 2,976; fees 24 | 0; clearing balance 0 |
| Drawer | expected 10,300, counted 10,250 | 6910 debit 50 | shortage 50 explained by C3 |

These figures are recomputed in `tests/unit/posting-examples.test.ts`; Phase 3C adds a database
test that posts the same synthetic day through the real functions and compares both columns.

## 6. Who reconciles what

- Cashier: counts the drawer (existing).
- Restaurant owner / shift reviewer: reviews shifts (`restaurant.shift.review`).
- Accountant or owner (`finance.payment.reconcile`): settlement reports, imports, matching, daily
  cash closing, bank reconciliation.
- Owner or authorised approver (`finance.adjustment.approve`): approves write-offs of unexplained
  differences, as approved journals with a reason. No difference is written off automatically.

## 7. Explained and unexplained differences (Phase 3C)

`ledger_reconcile_account_items(period, account, statement balance, items, explanation)` stores, per
account and period: ledger balance, statement balance, **explained** and **unexplained** amounts.
ledger = statement + explained + unexplained.

| Item | Accepted only when |
| --- | --- |
| Outstanding settlement | It lists the card/wallet payments taken on or before the period end that map to this clearing account and have no settlement report dated by the period end; their total equals the amount (`ledger_unsettled_payments` lists them) |
| Deposit in transit / unpresented payment | It lists unmatched ledger lines of this account (debits / credits) dated by the period end |
| Pending correction | It points to a submitted or posted correcting journal on this account, with evidence |

Anything else stays unexplained. A written explanation is required and kept, but it does not count as
evidence: the period checklist item `no_unexplained_differences` stays red until the difference is
explained by evidence or corrected by an approved journal. Clearing accounts are never forced to zero
with invented entries.
