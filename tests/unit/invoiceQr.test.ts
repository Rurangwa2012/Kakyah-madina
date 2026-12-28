import { describe, expect, it } from "vitest";
import { decodeInvoiceQr, invoiceQrPayload, isSaudiVatNumber, qrTimestamp, tlv } from "@/lib/invoiceQr";

// Values from the example in ZATCA's E-invoicing Detailed Technical Guideline (seller name, VAT number,
// timestamp). The guideline's encoded example begins "ARdBaG1lZCBNb2hhbWVkIEFMIEFobWFkeQIP": tag 1, length 23,
// the name, then tag 2 with length 15.
const example = {
  sellerName: "Ahmed Mohamed AL Ahmady",
  vatNumber: "301121971500003",
  timestampIso: "2022-03-13T14:40:40Z",
  totalIncVat: "1108.90",
  vatAmount: "144.90",
};

describe("ZATCA Phase 1 QR (TLV, Base64)", () => {
  it("encodes tag and length as single binary bytes, value as UTF-8", () => {
    expect(Array.from(tlv(2, "21"))).toEqual([2, 2, 0x32, 0x31]);
  });

  it("matches the start of the guideline's example encoding", () => {
    expect(invoiceQrPayload(example).startsWith("ARdBaG1lZCBNb2hhbWVkIEFMIEFobWFkeQIP")).toBe(true);
  });

  it("round-trips all five fields with no separators", () => {
    expect(decodeInvoiceQr(invoiceQrPayload(example))).toEqual({ 1: example.sellerName, 2: example.vatNumber, 3: example.timestampIso, 4: "1108.90", 5: "144.90" });
  });

  it("counts Arabic seller names in UTF-8 bytes, not characters", () => {
    const name = "مطعم كاك يه";
    const field = tlv(1, name);
    expect(field[1]).toBe(new TextEncoder().encode(name).length);
    expect(decodeInvoiceQr(invoiceQrPayload({ ...example, sellerName: name }))[1]).toBe(name);
  });

  it("refuses values that do not fit a one-byte length", () => {
    expect(() => tlv(1, "x".repeat(256))).toThrow(/longer than 255/);
  });

  it("produces nothing without a valid 15-digit VAT number (never invented)", () => {
    expect(invoiceQrPayload({ ...example, vatNumber: "" })).toBe("");
    expect(invoiceQrPayload({ ...example, vatNumber: "123" })).toBe("");
    expect(isSaudiVatNumber("300000000000003")).toBe(true);
    expect(isSaudiVatNumber("400000000000003")).toBe(false);
  });

  it("formats the timestamp without milliseconds", () => {
    expect(qrTimestamp(Date.UTC(2022, 2, 13, 14, 40, 40, 123))).toBe("2022-03-13T14:40:40Z");
  });
});
