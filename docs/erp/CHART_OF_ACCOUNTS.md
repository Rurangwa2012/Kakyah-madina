# Chart of accounts (Phase 3B, implemented — provisional)

Status: **implemented as a configurable template, provisionally approved by the owner (2026-12-28) and
subject to the accountant's review.** The table below is generated from `public.account_templates`
(migration `202612280001_phase3b_ledger_core.sql`): 65 accounts. No balances are listed: opening
balances come only from accountant-verified figures, entered as an opening journal approved by a
second person (ACCOUNTING.md).

- Each legal entity gets its own copy (`ledger_accounts`) when it is created; entities never share a ledger.
- Business and branch are **dimensions on each journal line**, not separate accounts.
- Posting rules use **mapping keys** (`account_mappings`); a controller with `finance.adjustment.approve`
  can re-map a key per entity or per business, add accounts or deactivate unused ones (Finance → Accounting
  settings). An account with a balance cannot be deactivated.
- Names in English, Arabic and Malay. Normal balance: D = debit, C = credit. CF = cash-flow section.
- Contra accounts: 1590 accumulated depreciation (credit-normal asset), 4180 sales returns (debit-normal revenue).

| Code | Name (EN) | Arabic | Malay | Class / group | D/C | CF | Rec. | Mapping keys |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1110 | Cash in drawers | النقد في الأدراج | Tunai dalam laci | asset / cash | D |  | yes | cash.drawer |
| 1120 | Cash in safe | النقد في الخزنة | Tunai dalam peti besi | asset / cash | D |  | yes | cash.safe |
| 1130 | Cash in transit to bank | نقد في الطريق إلى البنك | Tunai dalam transit ke bank | asset / cash | D |  | yes | cash.transit |
| 1150 | Bank — main account | البنك — الحساب الرئيسي | Bank — akaun utama | asset / cash | D |  | yes | bank.main |
| 1210 | Card clearing — mada | تسوية بطاقات مدى | Penjelasan kad mada | asset / current_asset | D | operating | yes | clearing.mada |
| 1211 | Card clearing — Visa / Mastercard | تسوية بطاقات فيزا وماستركارد | Penjelasan kad Visa / Mastercard | asset / current_asset | D | operating | yes | clearing.card |
| 1212 | Clearing — Apple Pay and wallets | تسوية آبل باي والمحافظ | Penjelasan Apple Pay dan dompet | asset / current_asset | D | operating | yes | clearing.mobile |
| 1213 | Clearing — other electronic payments | تسوية مدفوعات إلكترونية أخرى | Penjelasan pembayaran elektronik lain | asset / current_asset | D | operating | yes | clearing.other |
| 1220 | Bank transfers to identify | تحويلات بنكية قيد التحديد | Pindahan bank untuk dikenal pasti | asset / current_asset | D | operating | yes | clearing.transfer |
| 1230 | Accounts receivable — customers | ذمم مدينة — العملاء | Akaun belum terima — pelanggan | asset / current_asset | D | operating |  | ar.customers |
| 1240 | Staff advances and shortages | سلف وعجز الموظفين | Pendahuluan dan kekurangan kakitangan | asset / current_asset | D | operating |  | ar.staff |
| 1250 | Due from related businesses | مستحق من أعمال ذات علاقة | Terhutang daripada perniagaan berkaitan | asset / current_asset | D | operating |  | ic.due_from |
| 1310 | Inventory — food and beverage | المخزون — الأغذية والمشروبات | Inventori — makanan dan minuman | asset / current_asset | D | operating |  | inventory.food |
| 1320 | Inventory — packaging | المخزون — مواد التغليف | Inventori — pembungkusan | asset / current_asset | D | operating |  | inventory.packaging |
| 1330 | Inventory — laundry supplies | المخزون — مستلزمات المغسلة | Inventori — bekalan dobi | asset / current_asset | D | operating |  | inventory.laundry |
| 1410 | Input VAT recoverable | ضريبة القيمة المضافة على المدخلات | VAT input boleh dituntut | asset / current_asset | D | operating |  | vat.input |
| 1420 | Prepaid expenses | مصروفات مدفوعة مقدماً | Perbelanjaan prabayar | asset / current_asset | D | operating |  | asset.prepaid |
| 1510 | Equipment and furniture | المعدات والأثاث | Peralatan dan perabot | asset / noncurrent_asset | D | investing |  | fixed.equipment |
| 1590 | Accumulated depreciation | مجمع الإهلاك | Susut nilai terkumpul | asset / noncurrent_asset | C | investing |  | fixed.depreciation |
| 2110 | Accounts payable — suppliers | ذمم دائنة — الموردون | Akaun belum bayar — pembekal | liability / current_liability | C | operating |  | ap.suppliers |
| 2120 | Accrued expenses | مصروفات مستحقة | Perbelanjaan terakru | liability / current_liability | C | operating |  | liability.accrued |
| 2210 | Salaries payable | رواتب مستحقة | Gaji belum bayar | liability / current_liability | C | operating |  | payroll.payable |
| 2310 | Output VAT payable | ضريبة القيمة المضافة على المخرجات | VAT output perlu dibayar | liability / current_liability | C | operating |  | vat.output |
| 2320 | VAT settlement | تسوية ضريبة القيمة المضافة | Penyelesaian VAT | liability / current_liability | C | operating |  | vat.settlement |
| 2410 | Customer advances | دفعات مقدمة من العملاء | Pendahuluan pelanggan | liability / current_liability | C | operating |  | deposits.customers |
| 2420 | Refunds payable | مبالغ مستردة مستحقة الدفع | Bayaran balik belum bayar | liability / current_liability | C | operating |  | refunds.payable |
| 2440 | Refundable security deposits held | تأمينات مستردة محتفظ بها | Deposit sekuriti boleh dikembalikan | liability / current_liability | C | operating |  | deposits.security |
| 2510 | Profit distributions payable | توزيعات أرباح مستحقة | Agihan keuntungan belum bayar | liability / current_liability | C | financing |  | distributions.payable |
| 2520 | Due to related businesses | مستحق لأعمال ذات علاقة | Terhutang kepada perniagaan berkaitan | liability / current_liability | C | operating |  | ic.due_to |
| 2610 | Loans and financing | قروض وتمويل | Pinjaman dan pembiayaan | liability / noncurrent_liability | C | financing |  | financing.loans |
| 2620 | Lease liabilities | التزامات الإيجار | Liabiliti pajakan | liability / noncurrent_liability | C | financing |  | financing.leases |
| 2630 | Loans from owners (Phase 3C) | قروض من الملاك | Pinjaman daripada pemilik | liability / noncurrent_liability | C | financing |  | financing.owner_loans |
| 3100 | Owner's capital | رأس مال المالك | Modal pemilik | equity / equity | C | financing |  | equity.capital |
| 3200 | Owner's drawings | مسحوبات المالك | Pengeluaran pemilik | equity / equity | D | financing |  | equity.drawings |
| 3300 | Retained earnings | أرباح مبقاة | Pendapatan tertahan | equity / equity | C | financing |  | equity.retained |
| 3900 | Opening balance equity | حقوق ملكية الأرصدة الافتتاحية | Ekuiti baki pembukaan | equity / equity | C | financing |  | equity.opening |
| 4110 | Restaurant sales — counter | مبيعات المطعم — الكاونتر | Jualan restoran — kaunter | revenue / revenue | C | operating |  | sales.pos |
| 4120 | Restaurant sales — group / Umrah orders | مبيعات المطعم — طلبات المجموعات والعمرة | Jualan restoran — tempahan kumpulan / Umrah | revenue / revenue | C | operating |  | sales.group |
| 4130 | Restaurant sales — buffet | مبيعات المطعم — البوفيه | Jualan restoran — bufet | revenue / revenue | C | operating |  | sales.buffet |
| 4180 | Sales returns and refunds | مردودات ومستردات المبيعات | Pulangan dan bayaran balik jualan | revenue / contra_revenue | D | operating |  | sales.returns |
| 4210 | Catering revenue | إيرادات التموين | Hasil katering | revenue / revenue | C | operating |  | sales.catering |
| 4310 | Laundry revenue | إيرادات المغسلة | Hasil dobi | revenue / revenue | C | operating |  | sales.laundry |
| 4910 | Cash over | زيادة النقدية | Lebihan tunai | revenue / other_income | C | operating |  | cash.over |
| 4920 | Other income | إيرادات أخرى | Pendapatan lain | revenue / other_income | C | operating |  | income.other |
| 5110 | Cost of food and beverage sold | تكلفة الأغذية والمشروبات المباعة | Kos makanan dan minuman dijual | expense / cost_of_sales | D | operating |  | cogs.food, expense.ingredients |
| 5120 | Packaging used | مواد التغليف المستخدمة | Pembungkusan digunakan | expense / cost_of_sales | D | operating |  | cogs.packaging, expense.packaging |
| 5130 | Stock waste and spoilage | هدر وتلف المخزون | Pembaziran dan kerosakan stok | expense / cost_of_sales | D | operating |  | cogs.waste |
| 5140 | Stock count differences | فروقات جرد المخزون | Perbezaan kiraan stok | expense / cost_of_sales | D | operating |  | cogs.count_difference |
| 6110 | Salaries and wages | الرواتب والأجور | Gaji dan upah | expense / operating_expense | D | operating |  | payroll.expense, expense.salary |
| 6120 | Staff housing, visas and government fees | سكن الموظفين والتأشيرات والرسوم الحكومية | Penginapan, visa dan yuran kerajaan kakitangan | expense / operating_expense | D | operating |  |  |
| 6130 | Staff meals | وجبات الموظفين | Makanan kakitangan | expense / operating_expense | D | operating |  |  |
| 6210 | Rent | الإيجار | Sewa | expense / operating_expense | D | operating |  | expense.rent |
| 6220 | Electricity, water and gas | الكهرباء والماء والغاز | Elektrik, air dan gas | expense / operating_expense | D | operating |  | expense.electricity, expense.gas |
| 6230 | Telephone and internet | الهاتف والإنترنت | Telefon dan internet | expense / operating_expense | D | operating |  |  |
| 6310 | Maintenance and repairs | الصيانة والإصلاحات | Penyelenggaraan dan pembaikan | expense / operating_expense | D | operating |  | expense.maintenance |
| 6320 | Cleaning supplies | مواد التنظيف | Bekalan pembersihan | expense / operating_expense | D | operating |  | expense.cleaning |
| 6410 | Card and payment fees | رسوم البطاقات والمدفوعات | Caj kad dan pembayaran | expense / operating_expense | D | operating |  | fees.card |
| 6420 | Bank charges | الرسوم البنكية | Caj bank | expense / operating_expense | D | operating |  | fees.bank |
| 6510 | Marketing | التسويق | Pemasaran | expense / operating_expense | D | operating |  |  |
| 6610 | Transport and delivery | النقل والتوصيل | Pengangkutan dan penghantaran | expense / operating_expense | D | operating |  | expense.transport |
| 6710 | Licences and government fees | التراخيص والرسوم الحكومية | Lesen dan yuran kerajaan | expense / operating_expense | D | operating |  |  |
| 6810 | Professional fees | الأتعاب المهنية | Yuran profesional | expense / operating_expense | D | operating |  |  |
| 6910 | Cash short | عجز النقدية | Kekurangan tunai | expense / operating_expense | D | operating |  | cash.short |
| 6920 | Expenses under review | مصروفات قيد المراجعة | Perbelanjaan dalam semakan | expense / operating_expense | D | operating |  | expenses.review |
| 6990 | Other expenses | مصروفات أخرى | Perbelanjaan lain | expense / operating_expense | D | operating |  | expense.other |
| 6995 | Depreciation | الإهلاك | Susut nilai | expense / operating_expense | D | investing |  | depreciation.expense |

Expense categories map through `expense.<category>` keys (ingredients, packaging, gas, electricity,
transport, cleaning, salary, maintenance, other). A new category without a mapping is recorded normally and
its posting waits in the queue until a controller maps it.

## Open points for the accountant

1. Revenue net of discounts (recommended, matches today's receipts) or gross + 4190 discounts.
2. Separate group/Umrah revenue (4120) from counter sales (4110)? Recommended yes, the business
   already treats them separately.
3. One clearing account per card network (mada vs other cards) or per acquirer/terminal provider —
   depends on how settlements arrive (owner to share one sample statement per provider).
4. Which bank accounts exist (names only; numbers are not needed in the system).
5. Staff cost split (6110/6120/6130) and whether shortages are ever recovered from staff (1240).

