import { describe, expect, it } from "vitest";
import { EMPTY_MAPPING, mapRows, parseCsv, toHalalas, toIsoDate } from "@/utils/statementImport";

// Synthetic files in made-up layouts: the importer assumes no provider format; the person maps columns.

describe("statement import with column mapping", () => {
  it("reads quoted CSV with comma or semicolon separators", () => {
    expect(parseCsv('a,"b, c","d ""q"""\n1,2,3\n')).toEqual([["a", "b, c", 'd "q"'], ["1", "2", "3"]]);
    expect(parseCsv("x;y\r\n1;2")).toEqual([["x", "y"], ["1", "2"]]);
  });

  it("converts written amounts to halalas exactly", () => {
    expect(toHalalas("1,234.50")).toBe(123450);
    expect(toHalalas("1.234,50")).toBe(123450);
    expect(toHalalas("(12.00)")).toBe(-1200);
    expect(toHalalas("12.00-")).toBe(-1200);
    expect(toHalalas("SAR 0.10")).toBe(10);
    expect(toHalalas("abc")).toBeNull();
  });

  it("reads dates in the chosen format and rejects impossible ones", () => {
    expect(toIsoDate("05/03/2026", "DD/MM/YYYY")).toBe("2026-03-05");
    expect(toIsoDate("05/03/2026", "MM/DD/YYYY")).toBe("2026-05-03");
    expect(toIsoDate("2026-02-30", "YYYY-MM-DD")).toBeNull();
  });

  it("maps money-in / money-out columns and flags unreadable rows as blocking", () => {
    const rows = parseCsv("Date,Details,In,Out\n01/12/2026,Deposit,500.00,\n02/12/2026,Rent,,1200.00\nbad,row,1,\n");
    const { lines, issues } = mapRows(rows, { ...EMPTY_MAPPING, amount: null, moneyIn: 2, moneyOut: 3, dateFormat: "DD/MM/YYYY" });
    expect(lines.map((l) => [l.date, l.amount_halalas])).toEqual([
      ["2026-12-01", 50000],
      ["2026-12-02", -120000],
    ]);
    expect(issues).toEqual([{ row: 4, kind: "unreadable_date", blocking: true }]);
  });

  it("finds duplicates, fee mismatches, settlement dates before the sale, partial settlements and reversals", () => {
    const csv = [
      "Settled,Sale date,Ref,Gross,Fee,Net",
      "2026-12-03,2026-12-02,T1,100.00,0.80,99.20",
      "2026-12-03,2026-12-02,T1,100.00,0.80,99.20",
      "2026-12-03,2026-12-02,T2,50.00,1.00,48.00",
      "2026-12-01,2026-12-02,T3,10.00,0.00,10.00",
      "2026-12-04,2026-12-02,T4,60.00,0.00,60.00",
      "2026-12-05,2026-12-02,T4,40.00,0.00,40.00",
      "2026-12-06,2026-12-02,T5,30.00,0.00,30.00",
      "2026-12-07,2026-12-02,T5,-30.00,0.00,-30.00",
    ].join("\n");
    const { issues } = mapRows(parseCsv(csv), {
      ...EMPTY_MAPPING,
      description: null,
      reference: 2,
      amount: 5,
      gross: 3,
      fee: 4,
      transactionDate: 1,
    });
    const kinds = issues.map((i) => `${i.row}:${i.kind}`);
    expect(kinds).toContain("3:duplicate_in_file");
    expect(kinds).toContain("4:fee_mismatch");
    expect(kinds).toContain("5:settlement_before_transaction");
    expect(kinds).toContain("6:partial_settlement");
    expect(kinds).toContain("7:partial_settlement");
    expect(kinds).toContain("9:reversal");
    expect(issues.every((i) => !i.blocking)).toBe(true);
  });
});
