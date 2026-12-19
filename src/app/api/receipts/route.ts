import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { rateLimit } from "@/lib/rateLimit";
import { receiptFileName } from "@/utils/receipt";
import { isSafeReceiptHtml, isValidOrderNumber } from "@/utils/receiptGuard";

/**
 * Stores the first issued copy of a receipt.
 *
 * Security rules (Phase 1A):
 * - caller must be an active staff member;
 * - the order number must belong to an existing order of the stated kind;
 * - an issued receipt is never overwritten (reprints return the stored copy);
 * - receipt HTML may not contain scripts, event handlers or embedded frames.
 * Phase 1B moves receipt generation itself to the server.
 */
export async function POST(req: NextRequest) {
  const token = req.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  if (!token) {
    return NextResponse.json({ error: "Not signed in." }, { status: 401 });
  }
  if (!rateLimit(`receipts:${token.slice(-24)}`, 60, 60_000)) {
    return NextResponse.json({ error: "Too many requests. Wait a moment." }, { status: 429 });
  }

  let admin;
  try {
    admin = getSupabaseAdmin();
  } catch (err) {
    return NextResponse.json(
      { error: err instanceof Error ? err.message : "Missing service role key." },
      { status: 500 },
    );
  }

  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData.user) {
    return NextResponse.json({ error: "Invalid session." }, { status: 401 });
  }

  const { data: actor } = await admin
    .from("profiles")
    .select("id, active")
    .eq("id", authData.user.id)
    .maybeSingle();
  if (!actor?.active) {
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
  let lookup = admin.from(table).select("id").eq(column, orderNumber);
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
