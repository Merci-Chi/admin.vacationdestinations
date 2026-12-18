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
- Supabase-backed staff access, MFA enrollment/challenge, invitation-only setup and password recovery when configured. Role permissions are enforced in SQL with RLS, and an isolated public catalog & policy snapshot supports later integration.
- Queue processing Edge Function for Resend, intended to be invoked by a protected server scheduler.

## Production setup (do not skip)

1. Create or identify a **dedicated, authorized** Vacation Destinations Supabase project. The prior public checkout uses a different existing Edge Function. Inspect it before connecting; do not run this setup against an unrelated customer's database.
2. Review and run `supabase/setup.sql` once in a clean project with the tables absent, followed by `supabase/seed.sql`. Seed includes catalog, imported policy content, templates, rules and business settings; no demo guest records. If schema names already exist, migrate deliberately instead of running the initial setup script again.
3. In Authentication disable public sign-up for this staff-only project until the customer flow is designed. Set a correct site URL and narrowly scoped redirect URLs, including the admin site and the exact password-recovery/invite URL. Configure production SMTP, verified sending domain, and the Auth templates in `supabase/auth-templates/`. Verify the Auth variables under current Supabase documentation. Use staffed inboxes and verified sender addresses.
4. Invite a staff user in the Supabase dashboard. Once their auth user is created, assign the actual UUID and correct role with the SQL below; do not use guessed emails or UUIDs. Access is denied without a matching active staff row, even if Auth recognizes the email.

```sql
insert into public.vd_staff(user_id,name,role,active)
values ('REPLACE_WITH_INVITED_AUTH_USER_UUID','Jennifer','owner',true);
```

5. Fill `config.js` using the project URL and **publishable** or legacy anon key. Never use the service role key in client code. When configured, demo mode is automatically disabled and the sign-in screen requires staff access with authenticator MFA. Set `allowDemo: false` before publishing a production-only site.
6. Deploy the `vd-email-worker` Edge Function. Configure secrets `VD_WORKER_SECRET`, `RESEND_API_KEY`, `VD_FROM_EMAIL`, `VD_REPLY_TO` and the normal Supabase server-only project URL and service role key. Confirm sender/domain verification and use a test inbox. Configure protected POST invocation from a scheduler (e.g. Supabase Cron with secret stored in Vault, every few minutes) passing the worker secret and platform-compatible authentication. Never put secrets in the public repo or SQL history. Review server logs and test provider acceptance before enabling real delivery.
7. Test staff roles, MFA, documented terms acceptance, email jobs, cancellation, policy versions and guest intake in a staging project with test inboxes. The SQL and Edge Function have not been applied to a live project by this repository. All provider events, customer access and browser-level smoke tests need validation in the deployed environment.
8. Configure an authorized merchant processor, secure payment links/webhooks, public guest checkout and customer My Reservations using the integration plan in `INTEGRATION.md`. No card data should enter this Admin. Existing offline payment records require a unique externally verified payment reference.

## Important boundaries

- **No live data or emails until configuration.** Demo is a local-only preview. Published admin catalog and policy snapshots become available in the public data API after setting up Supabase, but the public website will continue serving its current hardcoded content until it is connected.
- Staff invitations/role changes currently use the Supabase dashboard and SQL; the Employee screen explains permissions. The repo includes sample branded authentication templates, not preconfigured SMTP.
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
