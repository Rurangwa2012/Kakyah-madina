import type { MenuItem } from "@/types";

export function inventoryStatus(
  quantity: number,
  minStock: number,
): "good" | "low" | "out" {
  if (quantity <= 0) return "out";
  if (quantity <= minStock) return "low";
  return "good";
}

export function formatOrderNumber(prefix: string, value: number): string {
  return `${prefix}-${String(value).padStart(4, "0")}`;
}

export function isExtraItem(item: Pick<MenuItem, "category"> & { is_extra?: boolean }): boolean {
  return item.is_extra === true || item.category === "Extras";
}

export function linesSummary(lines: Array<{ name: string; quantity: number }>): string {
  return lines.map((line) => `${line.name} × ${line.quantity}`).join(", ");
}

export function cn(...classes: Array<string | false | null | undefined>): string {
  return classes.filter(Boolean).join(" ");
}

const MOVEMENT_KEYS: Record<string, string> = {
  stock_in: "inventory.stockIn",
  stock_out: "inventory.stockOut",
  waste: "inventory.waste",
  correction: "inventory.correction",
  buffet_use: "inventory.buffetUse",
  count: "inventory.count",
};

/** Translation key for a stock movement type (falls back to the stored word). */
export function movementKey(type: string): string {
  return MOVEMENT_KEYS[type] ?? type;
}
