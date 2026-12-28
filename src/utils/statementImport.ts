/**
 * Bank and card-settlement statement import with user-chosen column mapping. No provider format is
 * assumed: the person maps the columns of the real file once (the mapping can be remembered per source).
 * Validation lists duplicates, unreadable rows, settlement dates before the transaction, fees that do not
 * add up, partial settlements and reversals before anything is imported.
 */

export type DateFormat = "YYYY-MM-DD" | "DD/MM/YYYY" | "MM/DD/YYYY";

export interface ColumnMapping {
  date: number;
  description: number | null;
  reference: number | null;
  /** One signed amount column, or separate money-in / money-out columns. */
  amount: number | null;
  moneyIn: number | null;
  moneyOut: number | null;
  /** Optional settlement columns (card / Hala reports). */
  gross: number | null;
  fee: number | null;
  transactionDate: number | null;
  dateFormat: DateFormat;
  hasHeader: boolean;
}

export interface MappedLine {
  row: number;
  date: string;
  description: string;
  reference: string;
  amount_halalas: number;
  gross_halalas: number | null;
  fee_halalas: number | null;
  transaction_date: string | null;
}

export type IssueKind =
  | "unreadable_date"
  | "unreadable_amount"
  | "duplicate_in_file"
  | "settlement_before_transaction"
  | "fee_mismatch"
  | "partial_settlement"
  | "reversal";

export interface Issue {
  row: number;
  kind: IssueKind;
  blocking: boolean;
}

/** Splits CSV text (comma or semicolon, quoted fields with "" escapes) into rows of cells. */
export function parseCsv(text: string): string[][] {
  const firstLine = text.split(/\r?\n/, 1)[0] ?? "";
  const delimiter = (firstLine.match(/;/g)?.length ?? 0) > (firstLine.match(/,/g)?.length ?? 0) ? ";" : ",";
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let quoted = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') {
        cell += '"';
        i += 1;
      } else if (ch === '"') quoted = false;
      else cell += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === delimiter) {
      row.push(cell.trim());
      cell = "";
    } else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && text[i + 1] === "\n") i += 1;
      row.push(cell.trim());
      if (row.some((c) => c !== "")) rows.push(row);
      row = [];
      cell = "";
    } else cell += ch;
  }
  row.push(cell.trim());
  if (row.some((c) => c !== "")) rows.push(row);
  return rows;
}

/** Converts a written amount to halalas: "1,234.50", "(12.00)", "-12", "12.00-", "SAR 5" → integer halalas. */
export function toHalalas(raw: string | undefined): number | null {
  if (raw === undefined) return null;
  let s = raw.replace(/[^\d.,()\-+]/g, "");
  if (!s) return null;
  let negative = false;
  if (/^\(.*\)$/.test(s)) {
    negative = true;
    s = s.slice(1, -1);
  }
  if (s.endsWith("-")) {
    negative = true;
    s = s.slice(0, -1);
  }
  if (s.startsWith("-")) {
    negative = !negative;
    s = s.slice(1);
  }
  s = s.replace(/^\+/, "");
  // "1.234,50" (comma decimals) vs "1,234.50"
  if (/,\d{1,2}$/.test(s) && !/\.\d{1,2}$/.test(s)) s = s.replace(/\./g, "").replace(",", ".");
  else s = s.replace(/,/g, "");
  if (!/^\d+(\.\d+)?$/.test(s)) return null;
  const value = Math.round(Number(s) * 100);
  return negative ? -value : value;
}

export function toIsoDate(raw: string | undefined, format: DateFormat): string | null {
  if (!raw) return null;
  const s = raw.trim().slice(0, 10);
  let y: string, m: string, d: string;
  if (format === "YYYY-MM-DD") {
    const r = s.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$/);
    if (!r) return null;
    [, y, m, d] = r;
  } else {
    const r = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$/);
    if (!r) return null;
    [d, m] = format === "DD/MM/YYYY" ? [r[1], r[2]] : [r[2], r[1]];
    y = r[3];
  }
  const iso = `${y}-${m.padStart(2, "0")}-${d.padStart(2, "0")}`;
  const check = new Date(`${iso}T00:00:00Z`);
  return Number.isNaN(check.getTime()) || check.toISOString().slice(0, 10) !== iso ? null : iso;
}

const cellAt = (cells: string[], index: number | null) => (index === null ? undefined : cells[index]);

export function mapRows(rows: string[][], mapping: ColumnMapping): { lines: MappedLine[]; issues: Issue[] } {
  const lines: MappedLine[] = [];
  const issues: Issue[] = [];
  const body = mapping.hasHeader ? rows.slice(1) : rows;
  body.forEach((cells, i) => {
    const row = i + (mapping.hasHeader ? 2 : 1);
    const date = toIsoDate(cellAt(cells, mapping.date), mapping.dateFormat);
    let amount: number | null;
    if (mapping.amount !== null) amount = toHalalas(cellAt(cells, mapping.amount));
    else {
      const moneyIn = toHalalas(cellAt(cells, mapping.moneyIn)) ?? 0;
      const moneyOut = toHalalas(cellAt(cells, mapping.moneyOut)) ?? 0;
      amount = cellAt(cells, mapping.moneyIn) || cellAt(cells, mapping.moneyOut) ? Math.abs(moneyIn) - Math.abs(moneyOut) : null;
    }
    if (!date) issues.push({ row, kind: "unreadable_date", blocking: true });
    if (amount === null) issues.push({ row, kind: "unreadable_amount", blocking: true });
    if (!date || amount === null) return;
    const transactionDate = mapping.transactionDate === null ? null : toIsoDate(cellAt(cells, mapping.transactionDate), mapping.dateFormat);
    lines.push({
      row,
      date,
      description: cellAt(cells, mapping.description) ?? "",
      reference: cellAt(cells, mapping.reference) ?? "",
      amount_halalas: amount,
      gross_halalas: mapping.gross === null ? null : toHalalas(cellAt(cells, mapping.gross)),
      fee_halalas: mapping.fee === null ? null : toHalalas(cellAt(cells, mapping.fee)),
      transaction_date: transactionDate,
    });
  });
  return { lines, issues: [...issues, ...validateLines(lines)] };
}

/** Checks that need the whole file. Only unreadable rows block the import; the rest are shown for review. */
export function validateLines(lines: MappedLine[]): Issue[] {
  const issues: Issue[] = [];
  const seen = new Map<string, number>();
  const byReference = new Map<string, MappedLine[]>();
  for (const l of lines) {
    const key = `${l.date}|${l.amount_halalas}|${l.reference}|${l.description}`;
    if (seen.has(key)) issues.push({ row: l.row, kind: "duplicate_in_file", blocking: false });
    else seen.set(key, l.row);
    if (l.transaction_date && l.transaction_date > l.date) issues.push({ row: l.row, kind: "settlement_before_transaction", blocking: false });
    if (l.gross_halalas !== null && l.fee_halalas !== null && Math.abs(l.gross_halalas) - Math.abs(l.fee_halalas) !== Math.abs(l.amount_halalas)) {
      issues.push({ row: l.row, kind: "fee_mismatch", blocking: false });
    }
    if (l.reference) byReference.set(l.reference, [...(byReference.get(l.reference) ?? []), l]);
  }
  for (const group of byReference.values()) {
    if (group.length < 2) continue;
    const positives = group.filter((l) => l.amount_halalas > 0);
    for (const l of group) {
      if (l.amount_halalas < 0 && positives.some((p) => p.amount_halalas === -l.amount_halalas)) issues.push({ row: l.row, kind: "reversal", blocking: false });
    }
    if (positives.length > 1) for (const p of positives) issues.push({ row: p.row, kind: "partial_settlement", blocking: false });
  }
  return issues.sort((a, b) => a.row - b.row);
}

export const EMPTY_MAPPING: ColumnMapping = {
  date: 0,
  description: 1,
  reference: null,
  amount: 2,
  moneyIn: null,
  moneyOut: null,
  gross: null,
  fee: null,
  transactionDate: null,
  dateFormat: "YYYY-MM-DD",
  hasHeader: true,
};
