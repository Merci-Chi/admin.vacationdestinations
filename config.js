// Public configuration only. Never put service-role, SMTP, or payment-provider secrets here.
export const config = Object.freeze({
  supabaseUrl: '',
  supabasePublishableKey: '',
  publicSiteUrl: 'https://vacationdestinationsfl.com',
  businessEmail: 'Reservations@vacationdestinationsfl.com',
  businessPhone: '(863) 345-0578',
  timeZone: 'America/New_York',
  // Demo is intentionally isolated from production; disabled automatically when configured.
  allowDemo: true
});
