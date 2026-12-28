# Emergency recovery procedures

Goal: restore service or access quickly **without** bypassing the financial audit controls. No
procedure here edits or deletes a posted journal entry, disables RLS, or turns off a trigger.

## Principles

1. Corrections are made only by **reversal or adjusting journals**, prepared by one person and approved
   by another, with a reason. Posted entries are never changed.
2. Every emergency action is written to the activity log (`audit_logs`) with who, when and why.
3. Emergency access is **temporary** and removed afterwards; the owner reviews the log.
4. Never use production credentials on a developer machine or in chat; never paste keys anywhere.

## Scenarios

| Situation | Do | Never |
| --- | --- | --- |
| Postings fail or are blocked (queue card shows them) | Read the error in Finance → Periods → Posting queue; fix the mapping or entity setting; press Retry. Sales are not affected | Insert journal rows by hand |
| A wrong amount was posted | Open the entry → "Prepare reversal", then prepare the correct journal; a second person approves both | Update or delete the entry |
| A closed period needs a correction | Request reopening with a reason; a different person with `finance.period.close` decides; correct; close again | Reopen alone, or edit the period row |
| The only approver is unavailable (maker–checker blocked) | Owner grants a second, named person the approval permission temporarily (Administration → Access), then revokes it; both changes are logged | Approve your own journal, or share a login |
| The owner loses the MFA device | Sign in with the backup authenticator (Admin → Security). Without one: run `scripts/db/owner-mfa-recovery.sql` in the Supabase SQL editor (owner's own dashboard login), which removes that person's factors and sessions and writes a chained `MFA_RECOVERY` audit entry; sign in and enrol two new devices | Turn off "Require MFA" for everyone |
| The last group owner account is lost | Run `scripts/db/grant-group-owner.sql` from the owner's machine for the confirmed replacement email (service role, logged as `GROUP_OWNER_GRANTED`) | Edit memberships directly |
| A key leaked (service role, anon) | Follow CREDENTIAL_ROTATION.md: new secret key, update Vercel, redeploy, disable the old keys, confirm the old key gets 401, review API/Auth logs and verify the audit chain | Keep using the old key |
| The audit chain check reports a changed entry | Do not edit anything; export the audit log, note the position, inform the owner; compare with the latest backup | Re-seal or delete entries |
| Live posting must stop | Nothing is deleted: leave the ledger active and fix the cause; events wait as blocked/failed and retry. There is no client path to switch the ledger off; it needs a reviewed migration with owner approval | Disable RLS or triggers |
| A migration fails in production | It rolls back as one transaction. Leave the app on the previous version (it remains compatible); report the error | Re-run with RLS disabled or drop policies |
| The new app misbehaves after a release | Redeploy the previous Vercel deployment ("Promote to production" on the last good build); the additive schema stays | Roll the database back to weaker policies |
| Data loss or corruption | Restore the latest backup into a **new** project first, compare, then decide with the owner whether to restore production | Restore over production without a comparison |

## Backup and restore

- Before every production migration: a full backup made by the owner (MIGRATIONS.md, section B).
- Point-in-time recovery (Supabase Pro) is recommended for the live project.
- A restore test on staging at least once per quarter: restore, run `scripts/db/verify-phase3b.sql`,
  compare counts of orders, payments, refunds and journal entries. Release-time restore test: RELEASE_PLAN.md §1.
