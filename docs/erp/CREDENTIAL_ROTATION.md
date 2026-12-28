# Production credential rotation (owner-authorized procedure)

Status: **prepared, not executed.** The production service-role key was inside the uploaded ZIP
(`.env.local`) in December 2026, so it must be treated as leaked. Rotation changes production and needs
the owner's separate, explicit approval. Claude never sees, requests or stores any key: the owner does
every step below in the Supabase and Vercel dashboards.

Sources: Supabase "Rotate a leaked or compromised API key"
(https://supabase.com/docs/guides/security/rotate-leaked-api-keys) and "API keys"
(https://supabase.com/docs/guides/api/api-keys), checked 2026-12-28. Supabase deprecates the legacy
`anon` / `service_role` keys in early 2027, so moving to publishable and secret keys is needed anyway.

## Before you start (15 minutes, quiet hour)

1. Root cause closed: the ZIP is deleted from every place it was shared; `.env.local` is in `.gitignore`
   (it is) and was never committed (checked with `git log --all -- .env.local`: no history).
2. Inventory of every place the old key is used — the app needs only two:
   | Where | Variable | Key type needed |
   | --- | --- | --- |
   | Vercel Production | `SUPABASE_SERVICE_ROLE_KEY` | secret key (server routes `/api/employees`, `/api/receipts`) |
   | Vercel Production | `NEXT_PUBLIC_SUPABASE_ANON_KEY` | publishable key (browser) |
   | Owner's computer (`.env.local`, seed script) | same names | delete; seeding production is refused anyway |
   | Any other tool, script, automation or person | — | list them; each gets its own secret key |
3. Dependency check: `npm audit` shows 0 vulnerabilities (Phase 3C); the app reads keys only from
   environment variables (no project URL or key is built into the code).

## Rotation (owner, about 20 minutes)

1. Supabase → production project → **Settings → API Keys** → create a **secret key** named
   `vercel-production`, and use the existing **publishable key**.
2. Vercel → Settings → Environment Variables → **Production**: replace `SUPABASE_SERVICE_ROLE_KEY` with the
   new secret key (mark Sensitive) and `NEXT_PUBLIC_SUPABASE_ANON_KEY` with the publishable key.
   Redeploy production (Deployments → latest → Redeploy).
3. Check the live site: sign in as owner and as cashier, make a test-free check (open reports, open a
   receipt). Employee creation and receipt upload use the new secret key.
4. Supabase → **Settings → API Keys → Legacy API keys → Disable**. This switches off both old keys, so the
   leaked `service_role` key stops working. Do not re-enable them later; move any missed client to a new key.
5. Supabase → **JWT signing keys**: rotate away from the legacy JWT secret as the guide describes (read the
   guide first: rotating can sign users out once; cashiers must sign in again).

## Verify the old key no longer works

From your own computer (never paste the key into chat), with the OLD key in a shell variable:

```
curl -s -o /dev/null -w "%{http_code}\n" "https://<project>.supabase.co/rest/v1/settings?select=id" \
  -H "apikey: $OLD_KEY" -H "Authorization: Bearer $OLD_KEY"
```

Expected: `401`. With the new secret key the same request returns `200`. Then remove the old key from
your shell history (`history -c`) and from any password manager entry.

## Access-log review

1. Supabase → **Logs → API (Edge) logs**: filter on requests that used the `service_role` key between the
   date the ZIP was shared and the rotation. Look for unknown IP addresses, unusual hours, bulk reads of
   `orders`, `payments`, `profiles`, `audit_logs`, or any write outside the app's two server routes.
2. **Logs → Auth logs**: new users, password resets, role changes you did not make.
3. In the app (after Phase 3C is deployed): Administration → Security → **Verify the audit log**, and
   Administration → Activity for `GROUP_OWNER_GRANTED`, membership changes and refunds.
4. Record the result (nothing found / what was found) in `docs/erp/SECURITY.md`.

## If something was found

Follow `EMERGENCY_RECOVERY.md`: keep the evidence, do not delete logs, rotate again, reset passwords of
affected accounts, and compare business records against the last backup before deciding anything.
