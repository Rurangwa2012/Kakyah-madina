"use client";

import { businessName } from "@/utils/businessName";
import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { useAccess } from "@/hooks/useAccess";
import { useI18n } from "@/i18n/I18nProvider";
import { workspaceHome, type WorkspaceId } from "@/services/access";
import { cn } from "@/utils/format";
import { WorkspaceIcon } from "@/components/WorkspaceIcon";

/** Shows the current workspace and business; switches to any other authorised one without signing in again. */
export function WorkspaceSwitcher({ current }: { current: WorkspaceId }) {
  const { access, workspaces, business } = useAccess();
  const { t, locale } = useI18n();
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    function onPointer(event: MouseEvent) {
      if (!rootRef.current?.contains(event.target as Node)) setOpen(false);
    }
    function onKey(event: KeyboardEvent) {
      if (event.key === "Escape") setOpen(false);
    }
    document.addEventListener("mousedown", onPointer);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onPointer);
      document.removeEventListener("keydown", onKey);
    };
  }, []);

  const subtitle = (w: WorkspaceId) =>
    w === "restaurant" || w === "catering" || w === "laundry"
      ? businessName(business(w), locale)
      : t(`grp.workspace.${w}Hint`);

  return (
    <div ref={rootRef} className="relative">
      <button
        type="button"
        data-testid="workspace-switcher"
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={() => setOpen((value) => !value)}
        className="flex w-full items-center gap-3 rounded-2xl bg-white/10 px-3 py-2.5 text-start hover:bg-white/15"
      >
        <WorkspaceIcon workspace={current} className="h-9 w-9 shrink-0" />
        <span className="min-w-0 flex-1">
          <span className="block text-[11px] uppercase tracking-wider text-[#cdb8a0]">{t("grp.switcher.current")}</span>
          <span className="block truncate text-sm font-bold text-white" data-testid="current-workspace">
            {t(`grp.workspace.${current}`)}
          </span>
          <span className="block truncate text-xs text-[#e4d3bd]">{subtitle(current)}</span>
        </span>
        <span aria-hidden className="text-[#cdb8a0]">▾</span>
      </button>
      {open ? (
        <div
          role="menu"
          aria-label={t("grp.switcher.title")}
          className="absolute inset-x-0 z-50 mt-2 overflow-hidden rounded-2xl border border-[var(--line)] bg-white text-[var(--ink)] shadow-xl"
        >
          <Link
            role="menuitem"
            href="/workspace"
            onClick={() => setOpen(false)}
            className="block border-b border-[var(--line)] px-4 py-3 text-sm font-semibold hover:bg-[var(--paper)]"
          >
            {t("grp.switcher.home")}
          </Link>
          {workspaces.map((w) => (
            <Link
              key={w}
              role="menuitem"
              href={workspaceHome(access, w)}
              onClick={() => setOpen(false)}
              data-testid={`switch-${w}`}
              className={cn(
                "flex items-center gap-3 px-4 py-3 hover:bg-[var(--paper)]",
                w === current && "bg-[var(--paper)]",
              )}
            >
              <WorkspaceIcon workspace={w} className="h-8 w-8 shrink-0" />
              <span className="min-w-0">
                <span className="block text-sm font-semibold">{t(`grp.workspace.${w}`)}</span>
                <span className="block truncate text-xs text-[var(--muted)]">{subtitle(w)}</span>
              </span>
            </Link>
          ))}
        </div>
      ) : null}
    </div>
  );
}
