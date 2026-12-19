import { describe, expect, it } from "vitest";
import { escapeHtml, isSafeReceiptHtml, isValidOrderNumber } from "@/utils/receiptGuard";
import { groupReceiptHtml, studentReceiptHtml } from "@/services/printer";
import type { RestaurantSettings, StudentOrder } from "@/types";

const settings = {
  restaurant_name: "Kak Yah Madina",
  receipt_footer: "Thank You",
  seller_legal_name_en: "Test Seller",
  seller_legal_name_ar: "بائع",
  vat_registration_number: "",
  address_ar: "",
  address_en: "",
} as unknown as RestaurantSettings;

describe("receipt guards", () => {
  it("accepts normal order numbers and rejects path tricks", () => {
    expect(isValidOrderNumber("S-0001")).toBe(true);
    expect(isValidOrderNumber("U-0042")).toBe(true);
    expect(isValidOrderNumber("../S-0001")).toBe(false);
    expect(isValidOrderNumber("S 0001")).toBe(false);
    expect(isValidOrderNumber("")).toBe(false);
  });

  it("rejects scripts, handlers and frames", () => {
    expect(isSafeReceiptHtml("<p>ok</p>")).toBe(true);
    expect(isSafeReceiptHtml("<script>alert(1)</script>")).toBe(false);
    expect(isSafeReceiptHtml('<img src=x onerror="alert(1)">')).toBe(false);
    expect(isSafeReceiptHtml('<a href="javascript:alert(1)">x</a>')).toBe(false);
    expect(isSafeReceiptHtml("<iframe src=x></iframe>")).toBe(false);
  });

  it("escapes HTML", () => {
    expect(escapeHtml(`<b>"x" & 'y'</b>`)).toBe("&lt;b&gt;&quot;x&quot; &amp; &#39;y&#39;&lt;/b&gt;");
  });

  it("real receipts pass the server guard", () => {
    const order = {
      order_number: "S-0001",
      lines: [{ menu_id: "m", name: "Nasi", quantity: 1, unit_price_halalas: 2000, total_halalas: 2000 }],
      subtotal_halalas: 2000,
      discount_halalas: 0,
      total_halalas: 2000,
      vat_amount_halalas: 261,
      subtotal_ex_vat_halalas: 1739,
      total_inc_vat_halalas: 2000,
      payment_method: "cash",
      cashier_name: "Cashier",
      created_at: Date.UTC(2026, 11, 19, 9),
    } as unknown as StudentOrder;
    expect(isSafeReceiptHtml(studentReceiptHtml(order, settings))).toBe(true);
    const group = groupReceiptHtml({
      order_number: "U-0001",
      group_name: "Group",
      contact_number: "05",
      location: "Hotel",
      food_description: "",
      quantity: 1,
      total_halalas: 2000,
      pickup_time: Date.UTC(2026, 11, 19, 9),
      payment_status: "paid",
      settings,
    });
    expect(isSafeReceiptHtml(group)).toBe(true);
  });

  it("customer text cannot inject markup into a group receipt", () => {
    const html = groupReceiptHtml({
      order_number: "U-0001",
      group_name: '<img src=x onerror="alert(1)">',
      contact_number: "<script>x</script>",
      location: "Hotel",
      food_description: "",
      quantity: 1,
      pickup_time: 0,
      payment_status: "not_paid",
      settings,
    });
    expect(html).not.toContain("<script>");
    expect(html).not.toContain("<img");
    expect(isSafeReceiptHtml(html)).toBe(true);
  });
});
