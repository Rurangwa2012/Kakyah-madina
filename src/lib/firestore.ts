// Historical file name from the Firebase era; the backend is Supabase.
// Audit identity (actor id, name, role, time) is stamped by the database
// trigger stamp_audit_identity(); the values sent here are ignored for clients.
import { getSupabase, throwIfError } from "@/lib/supabase";
import type { AuditAction, UserRole } from "@/types";

export async function writeAuditLog(input: {
  action: AuditAction;
  message: string;
  actor_id: string;
  actor_name: string;
  actor_role: UserRole;
  meta?: Record<string, string | number | boolean>;
}): Promise<void> {
  const { error } = await getSupabase().from("audit_logs").insert({
    action: input.action,
    message: input.message,
    meta: input.meta ?? null,
  });
  throwIfError(error);
}
