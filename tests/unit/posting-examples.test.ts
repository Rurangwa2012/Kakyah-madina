import { describe, expect, it } from "vitest";

// Independent recalculation of the worked examples in docs/erp/FINANCIAL_POSTING_RULES.md.
// Uses exact rational arithmetic (BigInt numerator/denominator), not the database's vat_split,
// so a mistake in either the document or the database rounding shows up here.

type Line = [account: string, debit: number, credit: number];

/** round(n × bps / (10000 + bps)), half away from zero, computed exactly for non-negative n. */
function inclusiveVat(n: number, bps = 1500): number {
  const num = BigInt(n) * BigInt(bps) * BigInt(2) + BigInt(10000 + bps);
  return Number(num / (BigInt(10000 + bps) * BigInt(2)));
}

/** round(a × b / c), half away from zero, exact, for non-negative values. */
function proportional(a: number, b: number, c: number): number {
  return Number((BigInt(a) * BigInt(b) * BigInt(2) + BigInt(c)) / (BigInt(c) * BigInt(2)));
}

function balanced(lines: Line[]): boolean {
  const debit = lines.reduce((s, [, d]) => s + d, 0);
  const credit = lines.reduce((s, [, , c]) => s + c, 0);
  return debit === credit && debit > 0 && lines.every(([, d, c]) => Number.isInteger(d + c) && (d === 0) !== (c === 0));
}

describe("posting rule examples", () => {
  it("S1 cash sale: 2,300 incl. VAT splits into 2,000 + 300", () => {
    expect(inclusiveVat(2300)).toBe(300);
    expect(balanced([["1110", 2300, 0], ["4110", 0, 2000], ["2310", 0, 300]])).toBe(true);
  });

  it("S2 split payment: 4,500 → VAT 587, net 3,913", () => {
    const vat = inclusiveVat(4500);
    expect(vat).toBe(587);
    expect(balanced([["1110", 1500, 0], ["1210", 3000, 0], ["4110", 0, 4500 - vat], ["2310", 0, vat]])).toBe(true);
  });

  it("R1/R2 partial refund of S2: 500 → VAT 65, net 435; payout clears the payable", () => {
    const vat = proportional(500, 587, 4500);
    expect(vat).toBe(65);
    expect(balanced([["4110", 500 - vat, 0], ["2310", vat, 0], ["2420", 0, 500]])).toBe(true);
    expect(balanced([["2420", 500, 0], ["1110", 0, 500]])).toBe(true);
  });

  it("G option A: deposit, completion with balance due, later payment", () => {
    const vat = inclusiveVat(120000);
    expect(vat).toBe(15652);
    expect(balanced([["1110", 50000, 0], ["2410", 0, 50000]])).toBe(true);
    expect(balanced([["2410", 50000, 0], ["1230", 70000, 0], ["4120", 0, 120000 - vat], ["2310", 0, vat]])).toBe(true);
    expect(balanced([["1210", 70000, 0], ["1230", 0, 70000]])).toBe(true);
  });

  it("G option B: VAT on the deposit, remainder at completion, same totals", () => {
    const depositVat = inclusiveVat(50000);
    expect(depositVat).toBe(6522);
    const total = inclusiveVat(120000);
    expect(balanced([["1110", 50000, 0], ["2410", 0, 50000 - depositVat], ["2310", 0, depositVat]])).toBe(true);
    const completion: Line[] = [["2410", 50000 - depositVat, 0], ["1230", 70000, 0], ["4120", 0, 120000 - total], ["2310", 0, total - depositVat]];
    expect(balanced(completion)).toBe(true);
    expect(total - depositVat).toBe(9130);
  });

  it("C shift: drawer account returns to zero after shortage and transfer to the safe", () => {
    const expected = 10000 + 2300 + 1500 - 500 - 3000;
    expect(expected).toBe(10300);
    const counted = 10250;
    const short = expected - counted;
    expect(short).toBe(50);
    const drawer = 10000 + 2300 + 1500 - 500 - 3000 - short - counted;
    expect(drawer).toBe(0);
  });

  it("P purchase and T settlement and M1 COGS balance", () => {
    expect(balanced([["1310", 10000, 0], ["1410", 1500, 0], ["2110", 0, 11500]])).toBe(true);
    expect(balanced([["2110", 5000, 0], ["1150", 0, 5000]])).toBe(true);
    expect(balanced([["1150", 2976, 0], ["6410", 24, 0], ["1210", 0, 3000]])).toBe(true);
    expect(0 + 10000 - 3500).toBe(6500);
  });

  it("exact rounding matches half-up at the .5 boundary", () => {
    // 23 × 1500 / 11500 = 3.0 exactly; 115 × 1500 / 11500 = 15.0; 1 × 1500/11500 = 0.13 → 0
    expect(inclusiveVat(23)).toBe(3);
    expect(inclusiveVat(115)).toBe(15);
    expect(inclusiveVat(1)).toBe(0);
    // 23 × 3 / 2 = 34.5 → 35 (half away from zero, like Postgres round(numeric))
    expect(proportional(23, 3, 2)).toBe(35);
  });
});
