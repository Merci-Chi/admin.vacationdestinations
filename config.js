// Public configuration only. Never put service-role, SMTP, or payment-provider secrets here.
export const config = Object.freeze({
  supabaseUrl: 'https://wfxuxrvygyzonkflpwoq.supabase.co',
  supabasePublishableKey: 'sb_publishable_e2h4t8AvCobzftt36UrDbw_NJGq8qlJ',
  publicSiteUrl: 'https://vacationdestinationfl.com',
  businessEmail: 'Reservations@vacationdestinationsfl.com',
  businessPhone: '(863) 345-0578',
  timeZone: 'America/New_York',
  // Demo is intentionally isolated from production; disabled automatically when configured.
  allowDemo: false
});
