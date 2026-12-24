# Vacation Destinations — Client Sites email delivery
Both `vd-email-worker` and `vd-mail-relay` run in Client Sites (`wfxuxrvygyzonkflpwoq`). No portal database, credentials, or OAuth storage is accessed.
 
## Deployment order
1. Apply `supabase/vd-mail-relay-receipts.sql` in Client Sites. The receipts table has RLS and service-role-only access.
2. Deploy `supabase/functions/vd-mail-relay/index.ts` and `supabase/functions/vd-email-worker/index.ts` in Client Sites. Gateway JWT verification is off only for these functions; each requires its own long random secret.
3. Set `VD_WORKER_SECRET` in Client Sites Edge Function secrets and the same value in Client Sites Vault under `vd_email_worker_secret`. Set a different long random `VD_MAIL_RELAY_SECRET` in Client Sites Edge Function secrets.
4. Establish a fresh sender authorization for reservations@vacationdestinationsfl.com. Use a Google OAuth web client with the Gmail API enabled. In Google's official OAuth Playground, use your own client ID and secret, offline access, and request only `openid email https://www.googleapis.com/auth/gmail.send`. Add `https://developers.google.com/oauthplayground` as an authorized redirect temporarily, sign in as the reservations mailbox, grant consent, and exchange the authorization code for a refresh token. Remove the temporary redirect afterward. A production or appropriate internal consent configuration is needed for durable renewal; external testing-mode tokens can expire after seven days. Do not export or reuse the portal's refresh token.
5. Store the Google client ID, Google client secret and newly issued refresh token in **Client Sites Edge Function secrets** as `VD_GOOGLE_CLIENT_ID`, `VD_GOOGLE_CLIENT_SECRET`, and `VD_GOOGLE_REFRESH_TOKEN`. Never commit or share these values. The relay verifies that the token has Gmail sending permission and the Google identity is the exact reservations mailbox.
6. Invoke the worker with `{"action":"health"}` and the worker secret. This performs no message delivery. If it fails, the authorized worker response includes a non-sensitive reason code.
7. Test a controlled delivery to an approved test address, then run `supabase/vd-email-schedule.sql`. The existing due jobs begin processing once scheduled, so review the queue before activation. Do not manually mark jobs sent.
8. Monitor Email Center. Sent requires the Gmail provider message ID. Reconcile failed or uncertain delivery before retrying. Expired or canceled payment links are never sent.

The old cross-project relay has been retired from this repository. No portal integration secrets should be needed for Vacation Destinations email delivery.
