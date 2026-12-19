import type { WorkspaceId } from "@/services/access";
import { cn } from "@/utils/format";

const COLORS: Record<WorkspaceId, string> = {
  restaurant: "bg-[var(--spice)] text-white",
  catering: "bg-[var(--gold)] text-[var(--ink)]",
  laundry: "bg-sky-700 text-white",
  finance: "bg-[var(--leaf)] text-white",
  admin: "bg-[#4a3428] text-white",
};

/** Simple line icons, no external assets. */
export function WorkspaceIcon({ workspace, className }: { workspace: WorkspaceId; className?: string }) {
  return (
    <span aria-hidden className={cn("inline-flex items-center justify-center rounded-xl", COLORS[workspace], className)}>
      <svg viewBox="0 0 24 24" className="h-1/2 w-1/2" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
        {workspace === "restaurant" ? (
          <>
            <path d="M7 3v8a2 2 0 0 0 2 2v8" />
            <path d="M5 3v6M9 3v6" />
            <path d="M17 21V3c-2.2 1.3-3 4-3 7h3" />
          </>
        ) : workspace === "catering" ? (
          <>
            <path d="M3 18h18" />
            <path d="M5 18a7 7 0 0 1 14 0" />
            <path d="M12 8V6" />
          </>
        ) : workspace === "laundry" ? (
          <>
            <rect x="4" y="3" width="16" height="18" rx="2" />
            <circle cx="12" cy="13" r="4.5" />
            <path d="M7 6.5h.01M10 6.5h.01" />
          </>
        ) : workspace === "finance" ? (
          <>
            <path d="M4 20V10M10 20V4M16 20v-7M22 20H2" />
          </>
        ) : (
          <>
            <circle cx="12" cy="8" r="3.5" />
            <path d="M5 20a7 7 0 0 1 14 0" />
          </>
        )}
      </svg>
    </span>
  );
}
