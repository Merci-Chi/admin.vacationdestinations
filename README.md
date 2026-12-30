# Vacation Destinations Admin

A responsive reservation-management portal built for Vacation Destinations, with the public site's teal/gold colors, Nunito Sans and Bree Serif typography, original logo/wordmark and selected resort photos.

## Start locally

Serve the repository root with a static HTTP server, for example:

```sh
python3 -m http.server 8080
```

Open http://localhost:8080. With blank Supabase settings the portal opens a **clearly labeled demonstration workspace**. Demo data is fictional, stored in that browser, and never transmitted to a real backend. Sign out to preview the staff login screen. Reset demo records in Settings.

## Included

- Dashboard, reservation search/filter and manual intake, guest directory, eligibility review, documented terms acceptance, verified external payment tracking and guarded reservation confirmation.
- Calendar, status history, internal notes, destination/package editing, basic payment totals and CSV export (manager/owner).
- Branded email template previews and reservation email queue; editable automation timing; individualized welcome-letter templates and printable confirmation/welcome documents.
- Published terms and policy version history, with the public site's existing policy text imported in plain text. The original public pages remain unchanged; review all language before publication. New policies begin as empty drafts.
- Supabase-backed staff access, role-based access and temporary-password setup and password recovery when configured. Role permissions are enforced in SQL with RLS, and an isolated public catalog & policy snapshot supports later integration.
- Queue processing Edge Function for Resend, intended to be invoked by a protected server scheduler.

## Production setup (do not skip)

1. Create or identify a **dedicated, authorized** Vacation Destinations Supabase project. The prior public checkout uses a different existing Edge Function. Inspect it before connecting; do not run this setup against an unrelated customer's database.
2. Review and run `supabase/setup.sql` once in a clean project with the tables absent, followed by `supabase/seed.sql`. Seed includes catalog, imported policy content, templates, rules and business settings; no demo guest records. If schema names already exist, migrate deliberately instead of running the initial setup script again.
3. For this shared project, keep the existing global signup settings unchanged. Portal access is granted by the active VD staff role, not by Auth sign-up or invitation status. Set a correct site URL and narrowly scoped redirect URLs, including the admin site and the exact password-recovery/invite URL. Configure production SMTP, verified sending domain, and the Auth templates in `supabase/auth-templates/`. Verify the Auth variables under current Supabase documentation. Use staffed inboxes and verified sender addresses.
4. Invite a staff user in the Supabase dashboard. Once their auth user is created, assign the actual UUID and correct role with the SQL below; do not use guessed emails or UUIDs. Access is denied without a matching active staff row, even if Auth recognizes the email.

```sql
insert into public.vd_staff(user_id,name,role,active)
values ('REPLACE_WITH_INVITED_AUTH_USER_UUID','Jennifer','owner',true);
```

5. Fill `config.js` using the project URL and **publishable** or legacy anon key. Never use the service role key in client code. When configured, demo mode is automatically disabled and the sign-in screen requires an active staff role, without an invitation requirement. Set `allowDemo: false` before publishing a production-only site.
6. Deploy the `vd-email-worker` Edge Function. Configure secrets `VD_WORKER_SECRET`, `VD_RESEND_API_KEY`, `VD_FROM_EMAIL`, `VD_REPLY_TO` and the normal Supabase server-only project URL and service role key. Confirm sender/domain verification and use a test inbox. Configure protected POST invocation from a scheduler (e.g. Supabase Cron with secret stored in Vault, every few minutes) passing the worker secret and platform-compatible authentication. Never put secrets in the public repo or SQL history. Review server logs and test provider acceptance before enabling real delivery.
7. Test staff roles, password sign-in, documented terms acceptance, email jobs, cancellation, policy versions and guest intake in a staging project with test inboxes. The SQL and Edge Function have not been applied to a live project by this repository. All provider events, customer access and browser-level smoke tests need validation in the deployed environment.
8. Configure an authorized merchant processor, secure payment links/webhooks, public guest checkout and customer My Reservations using the integration plan in `INTEGRATION.md`. No card data should enter this Admin. Existing offline payment records require a unique externally verified payment reference.

## Important boundaries

- **No live data or emails until configuration.** Demo is a local-only preview. Published admin catalog and policy snapshots become available in the public data API after setting up Supabase, but the public website will continue serving its current hardcoded content until it is connected.
- Staff account creation and role changes currently use the Supabase dashboard and SQL; the Employee screen explains permissions. The repo includes sample branded authentication templates, not preconfigured SMTP.
- Welcome letters are printable documents and branded email bodies. Automated PDF storage/attachment, provider delivery webhooks, direct inbox synchronization and real payment processing are follow-on integrations.
- Automatic confirmed-booking reminders run at 9 AM in the package's configured timezone (days relative to confirmed arrival/departure). Manual-trigger follow-ups and marketing are disabled for automatic delivery until purpose-built consent and deadline workflows are added. Rescheduling pending jobs will never intentionally resend already-delivered reminders. Failed/uncertain messages are flagged rather than automatically retried to avoid uncontrolled duplicates.
- Calendar shows requested/confirmed dates but is not a live resort inventory service. Staff must verify booking externally before confirming it.
- Staff may record signed terms only with documented evidence; website acceptance should use the exact policy versions in `vd_policy_versions` linked to `vd_policy_acceptances`. The admin requires eligibility approval, evidence of terms, required payment, dates, resort confirmation and travel instructions before confirmation.
- Public page images from the provided standalone repository were unavailable at time of development, so the original matching logo, wordmark and two resort photos were copied from Merci-Chi/Steadyhandsop/sites/vacationdestinations/images. The remaining catalog records preserve visible package names and existing legacy IDs without guessing unrelated photos.
- Use the existing checkout migration carefully; the new database currently uses typed JSON records with per-kind permissions and public-only snapshots. It is intentionally isolated from legacy checkout records pending integration.

## Verify

Run `node --check app.js`, `node --check backend.js`, and `node tests/demo.cjs`. With Playwright and a Chromium installation available, serve the root on port 8765 and run `node tests/smoke.cjs`; optionally set CHROMIUM_PATH to the browser executable. A successful production integration additionally requires database/RLS tests and actual test-email delivery.

### Catalog and email editor upgrade
Run `supabase/admin-upgrade.sql` after the initial schema and seed, then redeploy `vd-email-worker` to apply the branded delivered-email layout. The migration adds structured stay fields, public gallery and featured/sort columns, the five-featured limit, manager-only atomic reorder, a public resort-image bucket and an authenticated reviewed-email RPC. No actual messages are sent in the unsynced workspace. Local edits are persisted in the browser and are not migrated automatically. The public website must independently query `vd_public_packages` with `featured=eq.true&order=sort_order.asc&limit=5` for the home page and `order=sort_order.asc` for all destinations. The existing public website is unchanged. Icons are offline Lucide 0.468.0, with the license in LUCIDE-LICENSE.txt. Browser workflow test: serve the repository at http://127.0.0.1:8765 and run `node tests/admin-workflows.cjs` with Playwright Chromium installed.

### Policy dates and provider connections (December 18, 2026)

After the original `supabase/setup.sql`, `supabase/seed.sql` and `supabase/admin-upgrade.sql`, run `supabase/policies-integrations.sql`. It inserts the existing Cookie Policy only if it is missing and establishes the read-only staff provider-status catalog. Existing saved workspaces acquire the missing Cookie Policy without resetting anything.

The public Vacation Destinations policy page reads `vd_public_policies` through the existing Client Sites project's publishable key. Published versions are dated by the database's `published_at` field; draft saves do not alter the public date. Existing imported version-one policies retain their static formatting and known original dates. If unavailable, the public site retains the current documents. Configure this admin's `config.js` with the same authorized backend and grant the authorized staff accounts their appropriate roles before disabling local preview. Do not publish browser-local sample data to production.

Provider cards are read-only. The provider verification/connection handlers must upsert a status in `vd_integration_status` from their trusted server context after checking the actual Vacation Destinations connection, never based on browser claims. Valid provider IDs are `square`, `gmail`, `google-workspace`, `outlook`, and `other-email`. No connection is seeded as successful. The existing Steady Hands portal is linked for connection management; it is not assumed to share an authenticated session or client profile.

## New installation and categorized galleries

If `vd_public_packages` does not exist, run `supabase/install.sql` first. It creates all admin tables, validations, RPCs, storage permissions, public snapshots and integration status without modifying checkout/Square tables. Then authorize the owner, configure the public project URL and publishable key in config.js, and use **Destinations → Import website catalog**. This loads the exact bundled website data (no example reservations); existing records are skipped. For manual data import, use seed.sql then admin-upgrade.sql and policies-integrations.sql. Never run the upgrade before the base schema.

Display photos provide the hero/cover and can be browsed in order. Hotel and Activities galleries preserve original ordering; historical Food pictures are included in Activities. The public detail pages read categorized photo arrays from vd_public_packages; before the catalog is seeded or if the API cannot be reached, the original page is kept. Shared variant detail pages default to the first published package by sort order; an optional ?package=ID selects another variant's gallery.

The worker uses JWT verification OFF only when protected by the dedicated high-entropy VD_WORKER_SECRET on every POST. Store scheduler secrets in Vault and do not use a public/anonymous worker endpoint without that check. No photo-upload Edge Function is required: Storage and RLS enforce manager/owner permissions.
