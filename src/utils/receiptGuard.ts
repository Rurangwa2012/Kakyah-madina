/** Order numbers look like S-0001 or U-0042 (prefix is configurable). */
export function isValidOrderNumber(value: string): boolean {
  return /^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$/.test(value);
}

/**
 * Receipts are static HTML. Reject anything that could run code when a stored
 * receipt is opened: script tags, inline event handlers, javascript: URLs and
 * embedded frames or objects.
 */
export function isSafeReceiptHtml(html: string): boolean {
  if (/<\s*\/?\s*(script|iframe|object|embed|link|base|form)\b/i.test(html)) return false;
  // Look inside tags only, so escaped customer text such as "&lt;b onclick=" is fine.
  return !/<[^>]*(\son[a-z]+\s*=|javascript\s*:|srcdoc\s*=)/i.test(html);
}

/** Escape text before placing it inside receipt HTML. */
export function escapeHtml(value: unknown): string {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}
