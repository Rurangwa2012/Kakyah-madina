export type UserRole = "owner" | "cashier";

/** "card" means other cards; "mobile" is kept only for historical records. */
export type PaymentMethod =
  | "cash"
  | "mada"
  | "visa"
  | "card"
  | "apple_pay"
  | "bank_transfer"
  | "mobile"
  | "other";

/** Methods staff can choose today (the POS uses the first five). */
export const PAYMENT_METHODS: PaymentMethod[] = ["cash", "mada", "visa", "card", "apple_pay", "bank_transfer", "other"];

export type OrderStatus =
  | "draft"
  | "pending_payment"
  | "paid"
  | "completed"
  | "cancelled"
  | "partially_refunded"
  | "refunded";

export type GroupPaymentStatus =
  | "paid"
  | "not_paid"
  | "partially_paid"
  | "partially_refunded"
  | "refunded";

export type GroupOrderStatus = "pending" | "completed" | "cancelled";

export type GroupFulfillment = "pickup" | "delivery";

export type InventoryStatus = "good" | "low" | "out";

export type StockMovementType =
  | "stock_in"
  | "stock_out"
  | "waste"
  | "correction"
  | "buffet_use";

export type ExpenseCategory =
  | "ingredients"
  | "packaging"
  | "gas"
  | "electricity"
  | "transport"
  | "cleaning"
  | "salary"
  | "maintenance"
  | "other";

export type AuditAction =
  | "LOGIN"
  | "LOGOUT"
  | "ORDER_CREATED"
  | "ORDER_CANCELLED"
  | "ORDER_REFUNDED"
  | "RECEIPT_REPRINTED"
  | "STOCK_ADDED"
  | "WASTE_RECORDED"
  | "STOCK_UPDATED"
  | "GROUP_ORDER_CREATED"
  | "GROUP_ORDER_COMPLETED"
  | "GROUP_ORDER_CANCELLED"
  | "MENU_CREATED"
  | "MENU_UPDATED"
  | "MENU_PRICE_CHANGED"
  | "MENU_ARCHIVED"
  | "MENU_DELETED"
  | "EXPENSE_CREATED"
  | "EMPLOYEE_CREATED"
  | "EMPLOYEE_UPDATED"
  | "SETTINGS_UPDATED"
  | "BUFFET_UPDATED"
  | "SHIFT_OPENED"
  | "SHIFT_CLOSED"
  | "CASH_MOVEMENT"
  | "PAYMENT_COMPLETED"
  | "REFUND_REQUESTED"
  | "REFUND_APPROVED"
  | "REFUND_REJECTED"
  | "REFUND_SETTLED"
  | "GROUP_PAYMENT_RECORDED"
  | "SHIFT_REVIEWED"
  | "SETTLEMENT_RECORDED"
  | "PURCHASE_CREATED"
  | "SUPPLIER_PAYMENT_RECORDED"
  | "DISCOUNT_APPLIED"
  | "STOCK_ADJUSTED"
  | "ZATCA_SETTING_CHANGED";

export interface AppUser {
  id: string;
  name: string;
  email: string;
  role: UserRole;
  inventory_access: boolean;
  active: boolean;
  created_at: number;
  updated_at: number;
}

export interface MenuItem {
  id: string;
  name: string;
  category: string;
  price_halalas: number;
  image_url: string;
  available: boolean;
  sold_out: boolean;
  archived: boolean;
  is_extra: boolean;
  sort_order: number;
  created_at: number;
  updated_at: number;
}

export interface OrderLine {
  menu_id: string;
  name: string;
  quantity: number;
  unit_price_halalas: number;
  total_halalas: number;
}

export interface StudentOrder {
  id: string;
  order_number: string;
  type: "student";
  lines: OrderLine[];
  subtotal_halalas: number;
  discount_halalas: number;
  total_halalas: number;
  payment_method: PaymentMethod;
  status: OrderStatus;
  cashier_id: string;
  cashier_name: string;
  created_at: number;
  updated_at: number;
  date_key: string;
  vat_amount_halalas?: number;
  vat_rate_basis_points?: number;
  subtotal_ex_vat_halalas?: number;
  total_inc_vat_halalas?: number;
  terminal_id?: string;
  shift_id?: string;
  invoice_uuid?: string;
  zatca_status?: string;
}

export interface GroupOrder {
  id: string;
  order_number: string;
  type: "group";
  group_name: string;
  contact_number: string;
  location: string;
  food_description: string;
  lines: OrderLine[];
  quantity: number;
  fulfillment: GroupFulfillment;
  pickup_time: number;
  payment_status: GroupPaymentStatus;
  status: GroupOrderStatus;
  total_halalas: number;
  paid_halalas: number;
  refunded_halalas: number;
  balance_halalas: number;
  vat_amount_halalas: number;
  revenue_date: string;
  cancel_reason: string;
  /** Refundable security deposit currently held (Phase 3B); not part of paid_halalas. */
  security_deposit_held_halalas?: number;
  cashier_id: string;
  cashier_name: string;
  created_at: number;
  updated_at: number;
  date_key: string;
}

export interface InventoryItem {
  id: string;
  name: string;
  quantity: number;
  unit: string;
  min_stock: number;
  status: InventoryStatus;
  cost_halalas: number;
  reorder_level: number;
  last_updated: number;
  created_at: number;
}

export interface StockMovement {
  id: string;
  inventory_id: string;
  item_name: string;
  type: StockMovementType;
  quantity: number;
  unit: string;
  previous_quantity: number;
  new_quantity: number;
  note: string;
  created_by: string;
  created_by_name: string;
  created_at: number;
}

export interface BuffetTracking {
  id: string;
  date_key: string;
  food: string;
  prepared: number;
  sold: number;
  waste: number;
  remaining: number;
  created_by: string;
  created_by_name: string;
  created_at: number;
  updated_at: number;
}

export interface Expense {
  id: string;
  category: ExpenseCategory;
  description: string;
  amount_halalas: number;
  payment_method: PaymentMethod;
  date_key: string;
  created_by: string;
  created_by_name: string;
  created_at: number;
  /** Phase 3B: pending until someone else approves it in Finance; legacy for older rows. */
  approval_status?: "pending" | "approved" | "rejected" | "legacy";
}

export interface AuditLog {
  id: string;
  action: AuditAction;
  message: string;
  actor_id: string;
  actor_name: string;
  actor_role: UserRole;
  created_at: number;
  meta?: Record<string, string | number | boolean>;
}

export interface DailySummary {
  id: string;
  date: string;
  total_sales_halalas: number;
  student_sales_halalas: number;
  group_sales_halalas: number;
  cash_sales_halalas: number;
  card_sales_halalas: number;
  mobile_sales_halalas: number;
  mada_sales_halalas: number;
  apple_pay_sales_halalas: number;
  refunds_halalas: number;
  discounts_halalas: number;
  order_count: number;
  student_order_count: number;
  group_order_count: number;
  expenses_halalas: number;
  updated_at: number;
}

export interface RestaurantSettings {
  id: string;
  restaurant_name: string;
  currency: string;
  receipt_footer: string;
  student_order_prefix: string;
  group_order_prefix: string;
  payment_methods: PaymentMethod[];
  low_stock_alert: boolean;
  printer: {
    type: "browser" | "usb" | "bluetooth" | "network";
    paper_width_mm: number;
    network_address?: string;
  };
  owner_approval_required: boolean;
  vat_enabled: boolean;
  vat_inclusive: boolean;
  vat_rate_basis_points: number;
  vat_registration_number: string;
  seller_legal_name_ar: string;
  seller_legal_name_en: string;
  address_ar: string;
  address_en: string;
  require_open_shift: boolean;
  require_owner_mfa: boolean;
  lock_minutes: number;
  cashier_max_discount_halalas: number;
  default_terminal_id: string;
  updated_at: number;
}

export interface CounterDoc {
  id: string;
  value: number;
  prefix: string;
  updated_at: number;
}

export const MENU_CATEGORIES = [
  "Rice",
  "Chicken",
  "Beef",
  "Curry",
  "Vegetables",
  "Sides",
  "Drinks",
  "Extras",
] as const;

export const EXPENSE_CATEGORIES: ExpenseCategory[] = [
  "ingredients",
  "packaging",
  "gas",
  "electricity",
  "transport",
  "cleaning",
  "salary",
  "maintenance",
  "other",
];

export type RefundStatus = "pending" | "approved" | "rejected";
export type RefundSettlement = "none" | "awaiting_payout" | "pending_confirmation" | "settled" | "legacy";
export const REFUND_REASONS = [
  "wrong_item",
  "quality",
  "customer_cancelled",
  "duplicate_charge",
  "overcharge",
  "other",
] as const;
export type RefundReason = (typeof REFUND_REASONS)[number];

export interface Refund {
  id: string;
  refund_number: string;
  order_number: string;
  original_order_id: string | null;
  group_order_id: string | null;
  amount_halalas: number;
  vat_amount_halalas: number;
  ex_vat_halalas: number;
  revenue_reversal: boolean;
  reason_code: string;
  reason_note: string;
  payment_method: PaymentMethod;
  status: RefundStatus;
  settlement_status: RefundSettlement;
  requested_by_name: string;
  rejection_reason: string;
  settlement_reference: string;
  business_date: string;
  created_at: number;
  approved_at: number | null;
  settled_at: number | null;
}

export interface PaymentRecord {
  id: string;
  amount_halalas: number;
  payment_method: PaymentMethod;
  direction: "in" | "out";
  kind: "sale" | "group_deposit" | "group_payment" | "refund" | "security_deposit";
  transaction_reference: string;
  recorded_by_name: string;
  business_date: string;
  created_at: number;
}
