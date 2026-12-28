import { describe, expect, it } from "vitest";
import { csvAmount, parseStatement, toCsv } from "@/services/ledger";
import { visibleFinanceSections } from "@/components/finance/sections";

describe("finance CSV export", () => {
  it("quotes every cell and neutralises spreadsheet formulas", () => {
    const csv = toCsv(["a", "b"], [["=HYPERLINK(1)", "-12.50"], ['say "hi"', null]]);
    expect(csv).toBe('"a","b"\r\n"\'=HYPERLINK(1)","-12.50"\r\n"say ""hi""",""');
  });

  it("writes halalas as plain SAR decimals", () => {
    expect(csvAmount(2300)).toBe("23.00");
    expect(csvAmount(-5)).toBe("-0.05");
    expect(csvAmount(null)).toBe("");
  });
});

describe("bank statement CSV", () => {
  it("reads date, description, SAR amount and reference; skips headers and bad rows", () => {
    const lines = parseStatement("date,description,amount,reference\n2026-12-02,Hala settlement,29.76,HALA-1\n2026-12-03,Bank fee,-1.15,\nnot a row\n2026-12-04,Bad,abc,X");
    expect(lines).toEqual([
      { date: "2026-12-02", description: "Hala settlement", amount_halalas: 2976, reference: "HALA-1" },
      { date: "2026-12-03", description: "Bank fee", amount_halalas: -115, reference: "" },
    ]);
  });
});

describe("finance sections", () => {
  it("a person with only finance.summary sees the overview only", () => {
    expect(visibleFinanceSections((code) => code === "finance.summary").map((s) => s.href)).toEqual(["/finance"]);
  });
  it("an expense approver does not get journals or period closing", () => {
    const hrefs = visibleFinanceSections((code) => code === "finance.expense.approve").map((s) => s.href);
    expect(hrefs).toContain("/finance/expenses");
    expect(hrefs).not.toContain("/finance/journals");
    expect(hrefs).not.toContain("/finance/periods");
  });
});
