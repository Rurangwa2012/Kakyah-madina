import { getSupabase } from "@/lib/supabase";

export interface MfaReadinessPerson {
  user_id: string;
  name: string;
  sensitive_permissions: number;
  group_wide: boolean;
  verified_factors: number;
}

export interface MfaReadiness {
  require_admin_mfa: boolean;
  require_owner_mfa: boolean;
  people: MfaReadinessPerson[];
}

export interface AuditChainResult {
  ok: boolean;
  legacy_ok: boolean;
  legacy_rows: number;
  chained_rows: number;
  first_broken_seq: number | null;
  anchored_at: number;
}

export async function getMfaReadiness(): Promise<MfaReadiness> {
  const { data, error } = await getSupabase().rpc("mfa_readiness");
  if (error) throw error;
  return data as MfaReadiness;
}

export async function verifyAuditChain(): Promise<AuditChainResult> {
  const { data, error } = await getSupabase().rpc("audit_verify_chain");
  if (error) throw error;
  return data as AuditChainResult;
}
