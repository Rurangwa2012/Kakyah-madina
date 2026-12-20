import { it, expect } from "vitest";
import { messages } from "@/i18n/messages";
const g = messages.en.grp as unknown as Record<string, unknown>;
it("keys built from templates exist (nav, workspaces, roles, permissions)", () => {
  const miss: string[] = [];
  const need = [
    ...[
      "businesses",
      "employees",
      "roles",
      "activity",
      "groupSettings",
      "security",
      "cateringHome",
      "laundryHome",
      "financeHome",
    ].map((k) => ["nav", k]),
    ...[
      "restaurant",
      "catering",
      "laundry",
      "finance",
      "admin",
      "financeHint",
      "adminHint",
    ].map((k) => ["workspace", k]),
    ...["group", "restaurant", "catering", "laundry", "other"].map((k) => [
      "roles",
      "scope",
      k,
    ]),
    ...["catering", "laundry"].map((k) => ["ws", k, "subtitle"]),
    ...["preliminary", "preliminaryHint", "reconciled", "reconciledHint"].map((k) => ["status", k]),
    ...["local", "staging", "mismatch"].map((k) => ["env", k]),
    ...[
      "businesses",
      "employees",
      "roles",
      "activity",
      "groupSettings",
      "security",
    ].map((k) => ["admin", "hint", k]),
    ...[
      "group.businesses",
      "group.users",
      "group.roles",
      "group.audit",
      "group.security",
      "finance.consolidated",
      "business.access",
      "business.users",
      "business.settings",
      "business.audit",
      "finance.reports",
      "finance.summary",
      "restaurant.sell",
      "restaurant.inventory",
      "restaurant.kitchen",
      "restaurant.admin",
      "catering.manage",
      "catering.operate",
      "laundry.manage",
      "laundry.reception",
      "laundry.operate",
      "restaurant.menu",
      "restaurant.refund.request",
      "restaurant.refund.approve",
      "restaurant.refund.payout",
      "restaurant.inventory.manage",
      "restaurant.shift.close",
      "restaurant.shift.review",
      "finance.expense.record",
      "finance.expense.approve",
      "finance.journal.post",
      "finance.adjustment.approve",
      "finance.payment.reconcile",
      "finance.period.close",
      "finance.investor.manage",
      "finance.distribution.approve",
    ].map((k) => ["perm", k.replace(/\./g, "_")]),
  ];
  for (const p of need) {
    let v: unknown = g;
    for (const k of p) v = (v as Record<string, unknown> | undefined)?.[k];
    if (typeof v !== "string") miss.push(p.join("."));
  }
  expect(miss).toEqual([]);
});
