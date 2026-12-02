/* Local-only Supabase configuration for the review branch.
 * On a LAN test, set URL to the host computer's private IPv4 address and keep
 * the public/anon key from that same local stack. Never put service_role here.
 */
window.__BLOXFIRE_LOCAL_SUPABASE_URL = 'http://127.0.0.1:54321';
window.__BLOXFIRE_LOCAL_ASSET_ORIGIN = 'http://127.0.0.1:3000';
window.__BLOXFIRE_LOCAL_ANON_KEY = '';
window.__BLOXFIRE_PERSISTENCE_V2_ENABLED = false;
