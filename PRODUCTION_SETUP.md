# Production configuration (December 19, 2026)

Admin: https://admin.vacationdestinationfl.com
Public: https://vacationdestinationfl.com
Supabase project: wfxuxrvygyzonkflpwoq (shared project; do not change global Auth settings).

## Database
1. `supabase/install.sql` creates the admin schema and RLS. Existing checkout/payment tables are preserved.
2. `supabase/production-seed.sql` imports current public catalog, policies and draft templates without fictional guests. Existing records are preserved.
3. `supabase/production-intake.sql` connects newly inserted valid checkout requests to the admin, pending review. It does not assert terms versions or payment completion. Unknown packages remain in the original intake table for review. This SQL is safe to run again.

## Staff
An existing confirmed Supabase Auth account can sign in as soon as its active Vacation Destinations staff role is granted. No invitation is required. For an existing account with its own permanent password, add the exact user UUID using:
```sql
insert into public.vd_staff(user_id, name, role, active, setup_required)
values ('REPLACE_WITH_AUTH_USER_UUID', 'REPLACE_WITH_NAME', 'owner', true, false);
```
For a newly created account issued a temporary password, use `setup_required=true` instead so it must set its permanent password before accessing records. The dashboard requires password sign-in and an active role. Do not disable signup globally on a shared project; RLS requires an active staff record and a valid authenticated session.

## Functions
`vd-email-worker`: source at `supabase/functions/vd-email-worker/index.ts`. Deploy only when the provider and secrets are configured. JWT verification OFF; protected by `x-vd-worker-secret` on every POST. Required provider secrets: VD_WORKER_SECRET, VD_RESEND_API_KEY, VD_FROM_EMAIL, VD_REPLY_TO. Optional VD_BRAND_BASE_URL=https://admin.vacationdestinationfl.com. Supabase injects SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY; never use them in the browser. Schedule only after a controlled delivery test.

The public checkout currently calls `vd-square-checkout`, which was not present in the Supabase project's function list. The existing `vd-checkout-submit` is an older intake function, not Square payment processing. Do not replace any checkout or webhook function with guessed credentials; deploy and verify the authorized Square payment backend separately before activating customer payments. No Square or email-provider integration may be shown as connected without trusted verification.
