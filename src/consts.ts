// Place any global data in this file.
// You can import this data from anywhere in your site by using the `import` keyword.

export const SITE_TITLE = "Simic Systems";
export const SITE_DESCRIPTION = "Buy factory sealed MTG play booster boxes and collector booster displays online with secure checkout and US shipping.";

// Year founder Jacob Banghart started playing/collecting Magic: The Gathering.
export const FOUNDER_PLAYING_SINCE = 2014;

// The store closed on 2026-12-06 (every Stripe product archived in
// terraform/stripe/products.tf). The home page shows a closed notice instead
// of the hero search.
export const STORE_CLOSED = true;

// Cloudflare Turnstile site key for the contact form (public by design; from
// `mise run tf:cloudflare -- output -raw turnstile_site_key`). Empty = no
// widget. Local hosts use Cloudflare's always-pass test key instead.
export const TURNSTILE_SITE_KEY = "";
export const TURNSTILE_TEST_SITE_KEY = "1x00000000000000000000AA";
