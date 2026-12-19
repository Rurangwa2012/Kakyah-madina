import { describe, expect, it } from "vitest";
import { vatSplit } from "@/utils/tax";
import { formatSar, sarToHalalas } from "@/utils/money";

describe("money and VAT (unchanged behaviour)", () => {
  it("converts SAR to integer halalas", () => {
    expect(sarToHalalas(20)).toBe(2000);
    expect(sarToHalalas(8.5)).toBe(850);
    expect(formatSar(2000)).toBe("SAR 20.00");
  });

  it("splits 15% inclusive VAT like the database", () => {
    expect(vatSplit(2000, { vat_enabled: true, vat_inclusive: true, vat_rate_basis_points: 1500 })).toEqual({
      exVat: 1739,
      vat: 261,
      total: 2000,
    });
  });

  it("adds 15% exclusive VAT", () => {
    expect(vatSplit(2000, { vat_enabled: true, vat_inclusive: false, vat_rate_basis_points: 1500 })).toEqual({
      exVat: 2000,
      vat: 300,
      total: 2300,
    });
  });
});
