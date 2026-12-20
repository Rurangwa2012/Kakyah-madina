# Chart of accounts (Phase 3 proposal)

Status: **PROPOSAL for owner and accountant review.** Codes and names are suggestions; the
accountant may rename, renumber, add or remove accounts before Phase 3B. No balances are listed:
opening balances come only from accountant-verified figures (ACCOUNTING.md §9).

- One chart **template** for the group; each legal entity gets its own copy (`ledger_accounts`),
  so entities never share a ledger.
- Business (Restaurant, Catering, Laundry) and branch are **dimensions on each journal line**, not
  separate accounts, so one chart serves every business and reports filter by business.
- Posting rules refer to **mapping keys** (right column), which the accountant maps to accounts per
  legal entity and business. Changing an account never needs a code change.
- Account names will be stored in English, Arabic and Malay (`name`, `name_ar`, `name_ms`).
- Normal balance: D = debit, C = credit. "Control" = balance must equal its subledger.

## 1 Assets

| Code | Account | Normal | Mapping key / use |
| --- | --- | --- | --- |
| 1110 | Cash in drawers | D | `cash.drawer` — cash taken by an open shift (shift id on the line) |
| 1120 | Cash in safe | D | `cash.safe` — drawer cash moved to the safe at closing |
| 1130 | Cash in transit to bank | D | `cash.transit` — taken from the safe, not yet on the bank statement |
| 1150 | Bank — main account | D | `bank.<account>` — one account per real bank account (owner provides) |
| 1210 | Card clearing — mada | D | `clearing.mada` — card sales not yet settled by the acquirer |
| 1211 | Card clearing — Visa/Mastercard/other cards | D | `clearing.card` |
| 1212 | Clearing — Apple Pay / mobile wallets | D | `clearing.mobile` |
| 1213 | Clearing — Hala | D | `clearing.hala` (per provider when the owner confirms how Hala settles) |
| 1220 | Bank transfers to identify | D | `clearing.transfer` — customer transfers not yet matched to a statement line |
| 1230 | Accounts receivable — customers (control) | D | `ar.customers` — group orders/catering completed and unpaid |
| 1240 | Staff advances and shortages | D | `ar.staff` — only when the owner decides a shortage is recoverable |
| 1250 | Due from related businesses (intercompany) | D | `ic.due_from.<entity>` |
| 1310 | Inventory — food and beverage | D | `inventory.food` |
| 1320 | Inventory — packaging and consumables | D | `inventory.packaging` |
| 1330 | Inventory — laundry supplies (Phase 6) | D | `inventory.laundry` |
| 1410 | Input VAT recoverable | D | `vat.input` — VAT on purchases and expenses with a valid tax invoice |
| 1420 | Prepaid expenses (rent, licences) | D | `prepaid` |
| 1510 | Equipment and furniture | D | `fixed.equipment` (fixed assets register: later phase) |
| 1590 | Accumulated depreciation | C | `fixed.depreciation` |

## 2 Liabilities

| Code | Account | Normal | Mapping key / use |
| --- | --- | --- | --- |
| 2110 | Accounts payable — suppliers (control) | C | `ap.suppliers` — purchases on credit |
| 2120 | Accrued expenses | C | `accrued` — month-end accruals (approved journals) |
| 2210 | Salaries payable | C | `payroll.payable` |
| 2310 | Output VAT payable | C | `vat.output` — per legal entity |
| 2320 | VAT settlement account | C/D | `vat.settlement` — net VAT moved here when a return is filed |
| 2410 | Customer deposits (group orders, catering) | C | `deposits.customers` — money received before completion |
| 2420 | Refunds payable (approved, not yet paid out) | C | `refunds.payable` |
| 2430 | Gift vouchers / store credit (only if introduced) | C | `vouchers` |
| 2510 | Profit distributions payable | C | `distributions.payable` — created only by an approved distribution |
| 2520 | Due to related businesses (intercompany) | C | `ic.due_to.<entity>` |
| 2610 | Loans from owners/investors (per agreement) | C | `loans.<party>` — from documents only |

## 3 Equity

| Code | Account | Normal | Use |
| --- | --- | --- | --- |
| 3100 | Owner's capital | C | from documents |
| 3200 | Owner's drawings | D | withdrawals by the owner |
| 3300 | Retained earnings | C | year-end close |
| 3400 | Current period result | C | computed (not posted) |
| 3900 | Opening balance equity | C | the one approved opening entry per entity; cleared by the accountant |

## 4 Revenue (ex-VAT)

| Code | Account | Normal | Mapping key / use |
| --- | --- | --- | --- |
| 4110 | Restaurant sales — counter (POS) | C | `sales.pos` |
| 4120 | Restaurant sales — group / Umrah orders | C | `sales.group` |
| 4130 | Restaurant sales — buffet | C | `sales.buffet` (if the owner wants it separate) |
| 4190 | Sales discounts (if reported gross) | D | `sales.discounts` — only if the accountant prefers gross revenue + discounts |
| 4210 | Catering revenue (Phase 5) | C | `sales.catering` |
| 4310 | Laundry revenue (Phase 6) | C | `sales.laundry` |
| 4910 | Cash over (drawer surplus) | C | `cash.over` |
| 4920 | Other income | C | `income.other` |

Refunds are posted as reversals of the same revenue account (debit 41xx) so revenue reports show
net sales directly; a separate "Sales returns" account (4180) can be used if the accountant prefers.

## 5 Cost of sales

| Code | Account | Normal | Mapping key / use |
| --- | --- | --- | --- |
| 5110 | Cost of food and beverage sold | D | `cogs.food` — month-end periodic adjustment (ACCOUNTING.md §8.1) |
| 5120 | Packaging used | D | `cogs.packaging` |
| 5130 | Stock waste and spoilage | D | `cogs.waste` — from recorded waste/corrections |
| 5140 | Stock count differences | D/C | `cogs.count_difference` |

## 6 Operating expenses

Mapped from configurable expense categories (the existing categories map as shown).

| Code | Account | Current expense category |
| --- | --- | --- |
| 6110 | Salaries and wages | `salary` (until payroll journals exist) |
| 6120 | Staff housing, visas, iqama and GOSI | — (owner to confirm the split) |
| 6130 | Staff meals | — |
| 6210 | Rent | — |
| 6220 | Electricity, water and gas | `electricity`, `gas` |
| 6230 | Telephone and internet | — |
| 6310 | Maintenance and repairs | `maintenance` |
| 6320 | Cleaning supplies (non-stock) | `cleaning` |
| 6410 | Card and payment fees | settlement fees (automatic, not an expense category) |
| 6420 | Bank charges | — |
| 6510 | Marketing | — |
| 6610 | Transport and delivery | `transport` |
| 6710 | Licences, municipality and government fees | — |
| 6810 | Professional fees (accounting, legal) | — |
| 6910 | Cash short (drawer shortage) | from shift closing (automatic) |
| 6920 | Expenses under review | drawer expenses rejected after payment |
| 6990 | Other expenses | `other` |
| 6995 | Depreciation | later phase |

The existing expense categories are `ingredients`, `packaging`, `gas`, `electricity`, `transport`,
`cleaning`, `salary`, `maintenance`, `other`. Two need a decision:

- `ingredients` and `packaging` bought **as expenses** (small market purchases paid from the drawer,
  not entered through Purchases) are proposed to map to 5110 / 5120 *cost of sales directly*, because
  they are not counted into stock. Ingredients bought through **Purchases** go to inventory 1310.
  Both routes must not be used for the same goods (Phase 1B rule: a purchase is never also an expense).
- `salary` paid from the drawer is proposed to map to 6110 until payroll journals exist.

Categories become a configurable table in Phase 3B (names in three languages, account mapping,
active flag); the existing values are kept as the initial rows.

## 7 Open points for the accountant

1. Revenue net of discounts (recommended, matches today's receipts) or gross + 4190 discounts.
2. Separate group/Umrah revenue (4120) from counter sales (4110)? Recommended yes, the business
   already treats them separately.
3. One clearing account per card network (mada vs other cards) or per acquirer/terminal provider —
   depends on how settlements arrive (owner to share one sample statement per provider).
4. Which bank accounts exist (names only; numbers are not needed in the system).
5. Staff cost split (6110/6120/6130) and whether shortages are ever recovered from staff (1240).
