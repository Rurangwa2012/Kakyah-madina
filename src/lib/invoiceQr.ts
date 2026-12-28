/**
 * ZATCA Phase 1 (generation) QR payload for simplified tax invoices: TLV-encoded fields, Base64.
 * Tag 1 seller name, 2 VAT number, 3 timestamp, 4 total with VAT, 5 VAT total (E-invoicing Detailed
 * Technical Guideline). Tag and length are single binary bytes; the value is UTF-8; no separators.
 *
 * This produces the payload format only. It is NOT a claim of ZATCA compliance: Phase 2 (integration)
 * adds the XML hash, ECDSA signature and keys (tags 6–9) and must be validated with ZATCA's tools.
 */

export interface InvoiceQrFields {
  sellerName: string;
  vatNumber: string;
  timestampIso: string;
  totalIncVat: string;
  vatAmount: string;
}

const MAX_VALUE_BYTES = 255;

/** One TLV field. Values longer than 255 UTF-8 bytes cannot be expressed with a one-byte length. */
export function tlv(tag: number, value: string): Uint8Array {
  const bytes = new TextEncoder().encode(value);
  if (!Number.isInteger(tag) || tag < 1 || tag > 255) throw new Error(`Invalid TLV tag ${tag}`);
  if (bytes.length > MAX_VALUE_BYTES) throw new Error(`TLV value for tag ${tag} is longer than ${MAX_VALUE_BYTES} bytes`);
  const out = new Uint8Array(bytes.length + 2);
  out[0] = tag;
  out[1] = bytes.length;
  out.set(bytes, 2);
  return out;
}

function base64(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary);
}

/** Saudi VAT numbers are 15 digits, starting and ending with 3. */
export function isSaudiVatNumber(value: string): boolean {
  return /^3\d{13}3$/.test(value.trim());
}

/** Base64 TLV payload, or "" when the seller has no valid VAT number configured (never invented). */
export function invoiceQrPayload(input: InvoiceQrFields): string {
  if (!isSaudiVatNumber(input.vatNumber)) return "";
  const parts = [
    tlv(1, input.sellerName.trim()),
    tlv(2, input.vatNumber.trim()),
    tlv(3, input.timestampIso),
    tlv(4, input.totalIncVat),
    tlv(5, input.vatAmount),
  ];
  const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let offset = 0;
  for (const p of parts) {
    all.set(p, offset);
    offset += p.length;
  }
  return base64(all);
}

/** Reads a TLV payload back (used by tests and the receipt preview check). */
export function decodeInvoiceQr(payload: string): Record<number, string> {
  const binary = atob(payload);
  const bytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
  const out: Record<number, string> = {};
  let i = 0;
  while (i < bytes.length) {
    const tag = bytes[i];
    const len = bytes[i + 1];
    if (len === undefined || i + 2 + len > bytes.length) throw new Error("Truncated TLV payload");
    out[tag] = new TextDecoder().decode(bytes.slice(i + 2, i + 2 + len));
    i += 2 + len;
  }
  return out;
}

/** ISO 8601 timestamp without milliseconds (e.g. 2022-03-13T14:40:40Z). */
export function qrTimestamp(epochMs: number): string {
  return new Date(epochMs).toISOString().replace(/\.\d{3}Z$/, "Z");
}
