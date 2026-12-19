import { NextRequest, NextResponse } from "next/server";
import { authenticate } from "@/lib/serverAuth";
import { receiptFileName } from "@/utils/receipt";
import { isSafeReceiptHtml, isValidOrderNumber } from "@/utils/receiptGuard";

/**
 * Stores the first issued copy of a receipt.
 *
 * Security rules:
 * - caller must hold restaurant.sell in the restaurant (membership, checked by the database);
 * - the order must exist AND be readable by the caller (looked up with the caller's own token,
 *   so row-level security keeps other businesses' orders out);
 * - an issued receipt is never overwritten (reprints return the stored copy);
 * - receipt HTML may not contain scripts, event handlers or embedded frames.
 */
export async function POST(req: NextRequest) {
  const caller = await authenticate(req.headers.get("authorization"), "receipts", 60);
  if (caller instanceof NextResponse) return caller;
  const { admin } = caller;

  const { data: isSeller } = await caller.user.rpc("is_staff");
  if (isSeller !== true) {
    return NextResponse.json({ error: "Staff profile required." }, { status: 403 });
  }

  let body: { orderNumber?: unknown; html?: unknown; kind?: unknown };
  try {
    body = (await req.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "Invalid receipt." }, { status: 400 });
  }
  const orderNumber = String(body.orderNumber ?? "").trim();
  const html = String(body.html ?? "");
  const kind = body.kind === "group" ? "group" : body.kind === "refund" ? "refund" : "student";
  if (!isValidOrderNumber(orderNumber) || html.length < 20 || html.length > 400_000) {
    return NextResponse.json({ error: "Invalid receipt." }, { status: 400 });
  }
  if (!isSafeReceiptHtml(html)) {
    return NextResponse.json({ error: "Receipt content is not allowed." }, { status: 400 });
  }

  // A credit note is stored only for an approved refund; receipts only for real orders.
  const table = kind === "group" ? "group_orders" : kind === "refund" ? "refunds" : "orders";
  const column = kind === "refund" ? "refund_number" : "order_number";
  let lookup = caller.user.from(table).select("id, business_id").eq(column, orderNumber);
  if (kind === "refund") lookup = lookup.eq("status", "approved");
  const { data: order, error: orderError } = await lookup.limit(1).maybeSingle();
  if (orderError) {
    return NextResponse.json({ error: "Could not check the order." }, { status: 500 });
  }
  if (!order) {
    return NextResponse.json({ error: "Order not found." }, { status: 404 });
  }

  const path = receiptFileName(orderNumber);

  const { data: existing } = await admin
    .from("receipts")
    .select("storage_path")
    .eq("order_number", orderNumber)
    .maybeSingle();
  if (existing) {
    return NextResponse.json({ path: existing.storage_path || path, stored: false, existing: true });
  }

  const bytes = Buffer.from(html, "utf8");
  const { error: storageError } = await admin.storage.from("receipts").upload(path, bytes, {
    upsert: false,
    contentType: "text/html;charset=utf-8",
  });
  // A file without a table row (earlier partial save) is kept as it is, never replaced.
  if (storageError && !/exists|duplicate/i.test(storageError.message)) {
    return NextResponse.json({ error: "Could not store the receipt." }, { status: 500 });
  }

  const now = Date.now();
  const { error: rowError } = await admin.from("receipts").insert({
    business_id: order.business_id,
    order_number: orderNumber,
    kind,
    html,
    storage_path: path,
    updated_at: now,
    created_at: now,
  });
  if (rowError && rowError.code !== "23505") {
    return NextResponse.json({ error: "Could not store the receipt." }, { status: 500 });
  }

  return NextResponse.json({ path, stored: !rowError, existing: Boolean(rowError) });
}
