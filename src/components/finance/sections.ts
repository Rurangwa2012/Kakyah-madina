/** Finance workspace sections and the permissions that show them (the database checks again on every call). */
export const FINANCE_SECTIONS: Array<{ href: string; key: string; need: string[] }> = [
  { href: "/finance", key: "led.nav.overview", need: [] },
  { href: "/finance/ledger", key: "led.nav.ledger", need: ["finance.reports", "finance.journal.post"] },
  { href: "/finance/journals", key: "led.nav.journals", need: ["finance.journal.post", "finance.adjustment.approve"] },
  { href: "/finance/reports", key: "led.nav.reports", need: ["finance.reports"] },
  { href: "/finance/reconciliation", key: "led.nav.reconciliation", need: ["finance.payment.reconcile"] },
  { href: "/finance/expenses", key: "led.nav.expenses", need: ["finance.expense.approve"] },
  { href: "/finance/periods", key: "led.nav.periods", need: ["finance.period.close", "finance.journal.post"] },
  { href: "/finance/investors", key: "led.nav.investors", need: ["finance.investor.manage", "finance.distribution.approve"] },
  { href: "/finance/owners", key: "rel.nav.owners", need: ["finance.journal.post", "finance.adjustment.approve"] },
  { href: "/finance/opening", key: "rel.nav.opening", need: ["finance.journal.post"] },
  { href: "/finance/setup", key: "rel.nav.setup", need: ["finance.adjustment.approve", "finance.period.close", "finance.journal.post"] },
  { href: "/finance/settings", key: "led.nav.settings", need: ["finance.period.close", "finance.adjustment.approve", "business.settings"] },
];

export function visibleFinanceSections(has: (code: string) => boolean) {
  return FINANCE_SECTIONS.filter((s) => s.need.length === 0 || s.need.some(has));
}
