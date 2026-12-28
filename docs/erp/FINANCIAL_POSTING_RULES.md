# Financial posting rules (Phase 3B, implemented — provisional)

Status: **implemented in Phase 3B (2026-12-28, local only); accountant review pending.** Group deposits use
**option B (VAT at receipt)** as the owner decided; option A is kept below only for reference. Accounts are from
[CHART_OF_ACCOUNTS.md](CHART_OF_ACCOUNTS.md); in the database the rules use mapping keys, so the
accountant can change accounts without code changes. Architecture: [ACCOUNTING.md](ACCOUNTING.md).

All amounts are integer halalas (100 halalas = 1 SAR). Every example below is synthetic, balances
(debits = credits), and is recomputed independently by `tests/unit/posting-examples.test.ts`.

## 1. General rules

1. One journal entry per source event, posted in the same transaction as the event (outbox,
   ACCOUNTING.md §4). Idempotency key `source_type:source_id:event`.
2. Entry date = the event's Riyadh business date (`business_date` / `date_key`). A refund belongs to
   its approval day; group-order revenue to its completion day (Phase 1B rules, unchanged).
3. Business and branch come from the source row, never from the client. Legal entity comes from the
   business. No legal entity → event `blocked`, nothing posted.
4. VAT is never recalculated with a constant: sales use the order's stored `vat_amount_halalas`
   (computed by `vat_split` with the rate stored on the order); refunds use the refund's stored
   `vat_amount_halalas` (proportional, last refund takes the rounding remainder — Phase 1B).
5. Revenue is posted **net of discounts and ex-VAT** (open point 1 in the chart).
6. Payment method → debit account: `cash` → 1110 Cash in drawers (with the shift id);
   `mada` → 1210; `visa`/`card` → 1211; `apple_pay`/`mobile` → 1212; Hala → 1213 (once the owner
   confirms how Hala is recorded); `bank_transfer` → 1220 Transfers to identify; `other` → blocked
   until mapped.
7. Corrections: never edit. Reverse the entry (same lines, debit and credit swapped, linked by
   `reverses_entry_id`) and post the correct one, both approved (ACCOUNTING.md §7).

## 2. Rules by event

### S — Counter sales (`finalize_sale`)

**S1 Sale.** Dr payment account(s) by method (sum of `payments` rows of kind `sale`) · Cr 4110 Sales
(ex-VAT) · Cr 2310 Output VAT.

> **Example S1 — cash sale.** Menu 2,500, discount 200, charged 2,300 incl. 15% VAT.
> VAT = round(2,300 × 1500 / 11500) = 300; ex-VAT = 2,000.
>
> | Account | Debit | Credit |
> | --- | ---: | ---: |
> | 1110 Cash in drawers (shift) | 2,300 | |
> | 4110 Restaurant sales — counter | | 2,000 |
> | 2310 Output VAT | | 300 |

> **Example S2 — split payment.** Charged 4,500: 1,500 cash + 3,000 mada.
> VAT = round(4,500 × 1500 / 11500) = round(586.96) = 587; ex-VAT = 3,913.
>
> | Account | Debit | Credit |
> | --- | ---: | ---: |
> | 1110 Cash in drawers | 1,500 | |
> | 1210 Card clearing — mada | 3,000 | |
> | 4110 Sales — counter | | 3,913 |
> | 2310 Output VAT | | 587 |

### R — Refunds (`create_refund` → `approve_refund` → `confirm_refund_settlement`)

**R1 Approval of a refund of a completed sale** (revenue reversal): Dr 4110 (ex-VAT part) · Dr 2310
(VAT part) · Cr 2420 Refunds payable. **R2 Payout**: Dr 2420 · Cr 1110 (cash, from the paying
shift) or the clearing account of the original method (electronic, when confirmed).
Rejected refunds post nothing.

> **Example R1/R2 — partial refund of S2.** 500 approved.
> VAT part = round(500 × 587 / 4,500) = round(65.2) = 65; ex-VAT part = 435.
>
> | Entry | Account | Debit | Credit |
> | --- | --- | ---: | ---: |
> | R1 approval | 4110 Sales — counter | 435 | |
> | | 2310 Output VAT | 65 | |
> | | 2420 Refunds payable | | 500 |
> | R2 cash payout | 2420 Refunds payable | 500 | |
> | | 1110 Cash in drawers (paying shift) | | 500 |

**R3 Refund of money received for a group order whose revenue is not recognised** (deposit
returned, including cancelling a paid order): Dr 2410 Customer deposits · Cr 2420; payout as R2.
If the accountant chooses VAT at deposit (G1 option B), the VAT part is also reversed: Dr 2310.

### G — Group / Umrah orders

**G1 Deposit or payment received before completion** (`record_group_payment`, kind
`group_deposit`/`group_payment`): Dr payment account · Cr 2410 Customer deposits.

- **Option A (not used):** all VAT at completion. Deposit = liability only.
- **Option B (implemented, owner decision 2026-12-28 — Saudi tax point):** VAT on
  each deposit when received: Dr payment account · Cr 2410 (ex-VAT part) · Cr 2310 (VAT part); at
  completion only the VAT not yet declared is posted.

**G2 Completion** (`complete_group_order`, revenue day = completion day): Dr 2410 (everything
received so far) · Dr 1230 Receivable (balance not yet paid) · Cr 4120 Group sales (ex-VAT) ·
Cr 2310 Output VAT (order's stored VAT; under option B only the remainder).

**G3 Payment after completion**: Dr payment account · Cr 1230 Receivable.

> **Example G — Option A.** Group order 120,000 incl. VAT; VAT = round(120,000 × 1500/11500) =
> 15,652; ex-VAT 104,348. Deposit 50,000 cash; completed with 70,000 still due; paid later by mada.
>
> | Entry | Account | Debit | Credit |
> | --- | --- | ---: | ---: |
> | G1 deposit | 1110 Cash in drawers | 50,000 | |
> | | 2410 Customer deposits | | 50,000 |
> | G2 completion | 2410 Customer deposits | 50,000 | |
> | | 1230 Receivable — customer | 70,000 | |
> | | 4120 Sales — group orders | | 104,348 |
> | | 2310 Output VAT | | 15,652 |
> | G3 balance paid | 1210 Card clearing — mada | 70,000 | |
> | | 1230 Receivable — customer | | 70,000 |
>
> Under option B the deposit entry would be Dr 1110 50,000 · Cr 2410 43,478 · Cr 2310 6,522
> (round(50,000 × 1500/11500) = 6,522), and completion would credit 2310 with 15,652 − 6,522 = 9,130
> and debit 2410 with 43,478.

### C — Shifts and cash (`open_shift`, `record_cash_movement`, `close_shift`, `review_shift`)

**C1 Opening float**: Dr 1110 (shift) · Cr 1120 Cash in safe — opening cash taken from the safe.
**C2 Cash in / cash out** (existing `cash_movements`, free-text reason today): Phase 3B adds a
required **counter account** (safe, bank, owner capital, owner drawings, other income) chosen from a
list; Dr/Cr 1110 against it. Until chosen, the movement is `blocked`.
**C3 Shift close**: difference = counted − expected. Short: Dr 6910 Cash short · Cr 1110. Over:
Dr 1110 · Cr 4910 Cash over. Then the counted cash moves to the safe: Dr 1120 · Cr 1110 (so 1110
for that shift returns to zero). **C4 Bank deposit** (daily cash closing, §2 of RECONCILIATION.md):
Dr 1130 Cash in transit · Cr 1120; when it appears on the bank statement: Dr 1150 · Cr 1130.

> **Example C — one shift.** Float 10,000; cash sales 2,300 (S1) and 1,500 (S2); cash refund 500
> (R2); cash expense 3,000 (E1). Expected = 10,000 + 3,800 − 500 − 3,000 = 10,300. Counted 10,250.
>
> | Entry | Account | Debit | Credit |
> | --- | --- | ---: | ---: |
> | C1 float | 1110 Cash in drawers | 10,000 | |
> | | 1120 Cash in safe | | 10,000 |
> | C3 shortage | 6910 Cash short | 50 | |
> | | 1110 Cash in drawers | | 50 |
> | C3 to safe | 1120 Cash in safe | 10,250 | |
> | | 1110 Cash in drawers | | 10,250 |
>
> 1110 for the shift: +10,000 +2,300 +1,500 −500 −3,000 −50 −10,250 = 0.

### E — Expenses (`record_expense`, Phase 3B approval workflow)

**E1 Cash expense paid from a drawer** (existing flow, cash already left): Dr expense account by
category · Cr 1110 (shift). Approval afterwards (decision 6 in ACCOUNTING.md §12); if rejected:
Dr 6920 Expenses under review · Cr original expense account.
**E2 Other expenses** (bank, card): draft → approved → Dr expense · Dr 1410 Input VAT (only when a
valid tax invoice with the supplier's VAT number is attached) · Cr 1150 Bank / 2120 Accrued.

> **Example E1.** Gas bought from the drawer, 3,000, no tax invoice captured:
> Dr 6220 Electricity, water and gas 3,000 · Cr 1110 Cash in drawers 3,000.

### P — Purchases and suppliers (`create_purchase`, `record_supplier_payment`)

**P1 Purchase**: Dr 1310 Inventory (`subtotal_halalas`, ex-VAT) · Dr 1410 Input VAT
(`vat_halalas`, only with a valid tax invoice reference) · Cr 2110 Payable (`total_halalas`).
**P2 Supplier payment** (including the amount paid at purchase time): Dr 2110 · Cr paying account.
Supplier payments are not linked to a shift today, so Phase 3B adds a required **paid from**
choice (safe, bank account, drawer of an open shift). A purchase is never also an expense.

> **Example P.** Rice and chicken 10,000 + VAT 1,500 = 11,500 on credit; 5,000 paid by bank.
>
> | Entry | Account | Debit | Credit |
> | --- | --- | ---: | ---: |
> | P1 purchase | 1310 Inventory — food | 10,000 | |
> | | 1410 Input VAT | 1,500 | |
> | | 2110 Payable — supplier | | 11,500 |
> | P2 payment | 2110 Payable — supplier | 5,000 | |
> | | 1150 Bank | | 5,000 |

### T — Electronic settlements (`record_settlement_report`, manual Hala first)

**T1 Settlement received** (from a terminal/bank report, entered by `finance.payment.reconcile`):
Dr 1150 Bank (net received) · Dr 6410 Card fees (fees) · Cr clearing account (gross settled minus
refunds settled). A settlement report never creates sales (Phase 1B rule). Whatever stays in a
clearing account is unexplained and appears on the reconciliation (RECONCILIATION.md §3).

> **Example T.** The 3,000 mada of S2 settled next day with a 24 fee (synthetic):
> Dr 1150 Bank 2,976 · Dr 6410 Card fees 24 · Cr 1210 Card clearing — mada 3,000.
> If the acquirer charges VAT on its fee and issues a tax invoice, the accountant may split the fee
> into fee + input VAT.

### M — Month end (approved journals)

**M1 COGS (periodic weighted average)**: Dr 5110 · Cr 1310 by (opening + purchases − closing count
valued at weighted average cost).

> **Example M1.** Opening inventory 0 (first month of the ledger), purchases 10,000 (P1), closing
> count valued at 3,500 → COGS 6,500: Dr 5110 6,500 · Cr 1310 6,500.

**M2 Payroll**: Dr 6110 · Cr 2210; payment Dr 2210 · Cr 1150. **M3 Allocation** of shared costs
only by an approved rule. **M4 VAT return**: Dr 2310 · Cr 1410 · Cr/Dr 2320 for the net.
**M5 Distribution** (approved): Dr 3300 Retained earnings · Cr 2510 Distributions payable.

## 3. Mapping of existing records (for the historical migration)

| Existing record | Event | Rule | Notes |
| --- | --- | --- | --- |
| `orders` (completed) + `payments` kind `sale` | sale | S1 | orders before Phase 1B may have no `payments` rows: missing-information report |
| `refunds` approved, `revenue_reversal` true | approved | R1 | `settlement_status = legacy` refunds: report, no payout posting |
| `refunds` approved, `revenue_reversal` false | approved | R3 | deposit returned |
| `payments` direction `out`, kind `refund` | payout | R2 | |
| `payments` kind `group_deposit` / `group_payment` before completion | received | G1 | |
| `payments` kind `group_payment` after completion | received | G3 | |
| `group_orders` with `revenue_recognized_at` | completed | G2 | `legacy_paid_halalas` without payment rows: report |
| `shifts` (opening, closing) | opened / closed | C1, C3 | |
| `cash_movements` | in / out | C2 | needs counter account; old rows listed for the accountant |
| `expenses` | recorded | E1 / E2 | category → account mapping |
| `purchases`, `supplier_payments` | created / paid | P1, P2 | supplier payments: paid-from account needed |
| `settlement_reports` | recorded | T1 | |
| `daily_summaries` | — | none | a cache of the above; compared, never posted |

## 4. What is never posted automatically

Opening balances, salaries, allocations, depreciation, COGS, investor distributions and corrections
are approved journals entered by people with the right permission (ACCOUNTING.md §7). The system
proposes figures with their working; a person approves them.

## 5. Phase 3B additions (implemented)

| Event | Debit | Credit |
| --- | --- | --- |
| Security deposit received | payment account | 2440 Refundable security deposits |
| Security deposit returned | 2440 | payment account |
| Drawer → safe / bank / owner (cash out) | 1120 safe, 1150 bank, 3100 capital or 3200 drawings | 1110 drawer (no revenue, no expense); cash in is the mirror |
| Bank deposit of safe cash | 1150 bank | 1120 safe |
| Market expense (drawer) | expense.<category> (+ 1410 input VAT only if a tax invoice reference is given) | 1110 drawer |
| Expense rejected after posting | 6920 Expenses under review | expense account (ex-VAT); never deleted, the accountant decides the follow-up |
| Settlement report (Hala, mada, Visa) | 1150 bank (net) + 6410 fees | 1210/1211/1212 clearing (gross) — never revenue |
| Advance refund | 2410 (ex-VAT part) + 2310 (VAT part) | 2420 Refunds payable, then payment account on payout |
| Month-end COGS | 5110 Cost of goods sold | 1310 Inventory |
| Approved distribution | 3300 Retained earnings | 2510 Profit distributions payable (a payable, never a payment) |

Examples from the database tests (`005_phase3b_ledger.test.sql`, synthetic):
advance 50,000 → `1110 D 50000 · 2410 C 43478 · 2310 C 6522`; completion of the 120,000 order →
`1230 D 50000 · 2410 D 60869 · 4120 C 104348 · 2310 C 6521`; settlement 3,000 with 24 fee →
`1150 D 2976 · 6410 D 24 · 1210 C 3000`.

## Phase 3C rules

| Event | Source / event | Lines |
| --- | --- | --- |
| Legacy expense inside the migration window | `expense:<id>:legacy` | Dr `expense.<category>` (net) · Dr `vat.input` (only with a tax invoice) · Cr bank/safe by payment method |
| Supplier credit note | `supplier_credit:<id>:recorded` | Dr `ap.suppliers` (gross) · Cr `inventory.food` (net) · Cr `vat.input` (VAT, base negative) |
| Supplier paid from a drawer | `supplier_payment:<id>:paid` with `shift_id` | Dr `ap.suppliers` · Cr `cash.drawer` (shift subledger); the shift's expected cash falls by the amount |
| Owner capital paid in | `owner_transaction:<id>:approved` | Dr bank/safe · Cr `equity.capital` |
| Owner drawing | same | Dr `equity.drawings` · Cr bank/safe |
| Loan from an owner | same | Dr bank/safe · Cr `financing.owner_loans` (2630) |
| Loan repaid to an owner | same | Dr `financing.owner_loans` · Cr bank/safe (never more than the loan in the ledger) |
| Owner reimbursed for a business expense | same | Dr `expense.<category>` (net) · Dr `vat.input` (tax invoice only) · Cr bank/safe |
| Other payment to an owner | same | Dr the chosen expense/equity/liability account · Cr bank/safe |
| Opening balances | manual `opening` journal from the workbook | per item; customer advances Cr 2410 (net) + Cr 2310 (VAT already declared, tax code `advance`, order subledger); VAT payable line = total payable − advance VAT; difference to 3900 |

Owner money never moves through a cash drawer (`record_cash_transfer` refuses `owner_capital` /
`owner_drawings` since 3C). Every owner transaction is recorded by one person and approved by another.

Synthetic results (`007_phase3c_accounting.test.sql`): credit note 2,300 incl. 300 VAT →
`1310 C 2000 · 1410 C 300 · 2110 D 2300`; drawer purchase payment 2,000 → `1110 C 2000 · 2110 D 2000`;
advances 50,000 last month and 20,000 this month on a 120,000 order → VAT 6,522 (last month) + 2,609 +
6,521 at completion = 15,652; three partial refunds 700 + 800 + 800 of a 2,300 sale reverse exactly 300 VAT.
