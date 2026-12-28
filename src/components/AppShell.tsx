"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useState } from "react";
import { useAuth } from "@/hooks/useAuth";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { cn } from "@/utils/format";
import { SessionLock } from "@/components/SessionLock";
import { LanguageSwitcher } from "@/components/LanguageSwitcher";
import { WorkspaceSwitcher } from "@/components/WorkspaceSwitcher";
import { getSettings } from "@/services/catalog";
import type { WorkspaceId } from "@/services/access";
import { visibleFinanceSections } from "@/components/finance/sections";

interface NavItem {
  href: string;
  key: string;
  show?: boolean;
}

function useNav(workspace: WorkspaceId): NavItem[] {
  const { can, canGroup, access } = useAccess();
  const { profile } = useAuth();
  if (workspace === "restaurant") {
    const admin = can("restaurant", "restaurant.admin");
    const sell = can("restaurant", "restaurant.sell");
    const stock = admin || can("restaurant", "restaurant.inventory") || (sell && profile?.inventory_access === true);
    return [
      { href: "/restaurant/dashboard", key: "nav.dashboard", show: can("restaurant", "finance.reports") },
      { href: "/restaurant/pos", key: "nav.pos", show: sell },
      { href: "/restaurant/group-orders", key: "nav.groupOrders", show: sell },
      { href: "/restaurant/orders", key: admin ? "nav.orders" : "nav.todayOrders", show: sell },
      { href: "/restaurant/shifts", key: "nav.shifts", show: sell },
      { href: "/restaurant/kitchen", key: "grp.nav.kitchen", show: !sell && can("restaurant", "restaurant.kitchen") },
      { href: "/restaurant/menu", key: "nav.menu", show: can("restaurant", "restaurant.menu") },
      { href: "/restaurant/inventory", key: "nav.inventory", show: stock },
      { href: "/restaurant/purchases", key: "nav.purchases", show: admin },
      { href: "/restaurant/buffet", key: "nav.buffet", show: admin },
      { href: "/restaurant/expenses", key: "nav.expenses", show: can("restaurant", "finance.expense.record") },
      { href: "/restaurant/reports", key: "nav.reports", show: can("restaurant", "finance.reports") },
      { href: "/restaurant/reconciliation", key: "fin.nav.reconciliation", show: can("restaurant", "finance.payment.reconcile") },
      { href: "/restaurant/settings", key: "nav.settings", show: admin },
    ];
  }
  if (workspace === "admin") {
    const anyBusiness = (p: string) =>
      can("restaurant", p) || can("catering", p) || can("laundry", p) || can("other", p);
    return [
      { href: "/admin", key: "grp.nav.adminHome" },
      { href: "/admin/businesses", key: "grp.nav.businesses", show: canGroup("group.businesses") || anyBusiness("business.settings") },
      { href: "/admin/employees", key: "grp.nav.employees", show: canGroup("group.users") || anyBusiness("business.users") },
      { href: "/admin/roles", key: "grp.nav.roles", show: canGroup("group.roles") || canGroup("group.users") },
      { href: "/admin/activity", key: "grp.nav.activity", show: canGroup("group.audit") || anyBusiness("business.audit") },
      { href: "/admin/settings", key: "grp.nav.groupSettings", show: canGroup("group.businesses") },
      { href: "/admin/security", key: "grp.nav.security" },
    ];
  }
  if (workspace === "finance") {
    const has = (code: string) => canGroup(code) || access.businesses.some((b) => b.permissions.includes(code));
    return visibleFinanceSections(has).map((s) => ({ href: s.href, key: s.key }));
  }
  return [{ href: `/${workspace}`, key: `grp.nav.${workspace}Home` }];
}

export function AppShell({ workspace, children }: { workspace: WorkspaceId; children: React.ReactNode }) {
  const { profile, logout, online } = useAuth();
  const { access } = useAccess();
  const { t } = useI18n();
  const pathname = usePathname();
  const [lockMinutes, setLockMinutes] = useState(10);
  const nav = useNav(workspace).filter((item) => item.show !== false);
  const roleLabel =
    [...access.groupRoles, ...access.businesses.flatMap((b) => b.roles)].filter(Boolean)[0] ?? "";

  useEffect(() => {
    if (workspace !== "restaurant") return;
    void getSettings()
      .then((settings) => setLockMinutes(settings.lock_minutes || 10))
      .catch(() => setLockMinutes(10));
  }, [workspace]);

  return (
    <div className="min-h-screen md:grid md:grid-cols-[264px_1fr]">
      <aside className="no-print bg-[var(--ink)] text-[var(--panel)] md:sticky md:top-0 md:flex md:h-screen md:flex-col">
        <div className="flex items-center justify-between gap-3 px-4 pb-3 pt-4 md:block md:px-5 md:pt-6">
          <Link href="/workspace" className="block">
            <p className="text-[11px] font-semibold tracking-[0.3em] text-[var(--gold)]">KAK YAH GROUP</p>
            <p className="font-display text-xl leading-tight text-white">{t("grp.brand.erp")}</p>
          </Link>
          <div className="md:hidden">
            <LanguageSwitcher />
          </div>
        </div>
        <div className="px-3 pb-3 md:px-4">
          <WorkspaceSwitcher current={workspace} />
        </div>
        <nav
          aria-label={t(`grp.workspace.${workspace}`)}
          className="flex gap-1 overflow-x-auto px-3 pb-3 md:flex-1 md:flex-col md:overflow-y-auto md:px-4"
        >
          {nav.map((item) => {
            const active = pathname === item.href || (item.href !== "/admin" && item.href !== "/finance" && pathname?.startsWith(`${item.href}/`));
            return (
              <Link
                key={item.href}
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={cn(
                  "flex min-h-11 shrink-0 items-center rounded-xl px-3.5 text-sm font-semibold transition-colors",
                  active ? "bg-[var(--spice)] text-white" : "text-[#f1e4d3] hover:bg-white/10",
                )}
              >
                {t(item.key)}
              </Link>
            );
          })}
        </nav>
        <div className="hidden border-t border-white/10 px-4 py-4 md:block">
          <div className="mb-3 flex items-center gap-3">
            <span
              aria-hidden
              className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-[var(--gold)] text-sm font-bold text-[var(--ink)]"
            >
              {(profile?.name ?? "?").slice(0, 1).toUpperCase()}
            </span>
            <div className="min-w-0">
              <p className="truncate text-sm font-semibold text-white">{profile?.name}</p>
              <p className="truncate text-xs text-[#cdb8a0]">{roleLabel}</p>
            </div>
          </div>
          <div className="flex items-center justify-between gap-2 text-sm">
            <span
              className={cn(
                "rounded-full px-2.5 py-1 text-xs font-semibold",
                online ? "bg-emerald-100 text-emerald-800" : "bg-amber-100 text-amber-800",
              )}
            >
              {online ? t("online") : t("offline")}
            </span>
            <LanguageSwitcher up />
          </div>
          <div className="mt-3 flex gap-2">
            <button
              type="button"
              onClick={() => window.dispatchEvent(new Event("kak-yah-lock"))}
              className="min-h-10 flex-1 rounded-xl bg-white/10 text-sm font-semibold text-white hover:bg-white/15"
            >
              {t("lock.lock")}
            </button>
            <button
              type="button"
              onClick={() => void logout()}
              className="min-h-10 flex-1 rounded-xl bg-white/10 text-sm font-semibold text-white hover:bg-white/15"
            >
              {t("logout")}
            </button>
          </div>
        </div>
      </aside>
      <main className="min-w-0 p-4 md:p-6 lg:p-8">
        <div className="no-print mb-4 flex items-center justify-between gap-2 md:hidden">
          <span className="truncate text-sm font-semibold text-[var(--muted)]">{profile?.name}</span>
          <div className="flex gap-2">
            <button
              type="button"
              onClick={() => window.dispatchEvent(new Event("kak-yah-lock"))}
              className="min-h-10 rounded-xl border border-[var(--line)] bg-white px-3 text-sm font-semibold"
            >
              {t("lock.lock")}
            </button>
            <button
              type="button"
              onClick={() => void logout()}
              className="min-h-10 rounded-xl border border-[var(--line)] bg-white px-3 text-sm font-semibold"
            >
              {t("logout")}
            </button>
          </div>
        </div>
        <SessionLock minutes={lockMinutes}>{children}</SessionLock>
      </main>
    </div>
  );
}
