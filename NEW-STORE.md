# Start a new store from this repo

This repo is a complete, small-catalog Stripe storefront: Astro on Cloudflare
Workers, Stripe Checkout, Stripe Tax, a Terraform-managed catalog, order and
shipping emails, owner alerts, a daily drift check, and a deploy gate. It ran
simic.systems from March to December 2026. This guide turns a clone of it into
a new store.

Steps marked **(once, by hand)** happen in a dashboard and aren't in
Terraform. Everything else is code or Terraform in this repo.

Contents:

1. [How it fits together](#1-how-it-fits-together)
2. [Accounts you need](#2-accounts-you-need)
3. [Clone and rebrand](#3-clone-and-rebrand)
4. [Secrets](#4-secrets)
5. [Cloudflare](#5-cloudflare)
6. [Stripe](#6-stripe)
7. [Terraform state and the drift check](#7-terraform-state-and-the-drift-check)
8. [Analytics](#8-analytics-posthog)
9. [First deploy and smoke test](#9-first-deploy-and-smoke-test)
10. [Running the store day to day](#10-running-the-store-day-to-day)
11. [Gotchas we already paid for](#11-gotchas-we-already-paid-for)
12. [Closing a store](#12-closing-a-store)

---

## 1. How it fits together

```
browser ──> Cloudflare Worker (src/worker.ts: Astro SSR + cron)
              │  /api/products ─────> KV cache (60 s) ─> Stripe products/prices
              │  /api/create-checkout ─> reserves stock (product metadata.quantity),
              │                          creates a Stripe Checkout session
              │  /api/webhook <──────── Stripe events (order paid, expired, refunded,
              │                          disputed, catalog changed)
              │  cron */10 ─────────────> finds payments with tracking_number metadata,
              │                          emails "shipped"
              └─ send_email bindings ─> customer emails, owner alerts, contact form

terraform/stripe      products, prices, shipping rates, webhook endpoint (live + sandbox)
terraform/cloudflare  KV namespaces, Turnstile widget
terraform/github-ci   AWS OIDC role so the drift workflow can read Stripe TF state
```

- **Stripe is the database.** Products, prices, stock (`metadata.quantity`),
  orders and tracking numbers all live in Stripe. There is no other store of
  record.
- **Terraform owns the catalog,** except stock. Stock changes at runtime
  (checkout reserves it, the webhook releases it), so Terraform ignores
  `metadata.quantity`.
- Prices are looked up by `lookup_key` (= the product's `catalogKey`), never by
  `default_price` (the Stripe provider can't set that).

## 2. Accounts you need

| Service | Used for | Cost |
|---|---|---|
| Cloudflare (domain on it) | Worker hosting, KV, Email Routing + `send_email`, Images, Turnstile, registrar | domain + Workers Paid ($5/mo, shared across the account) |
| Stripe | Checkout, Stripe Tax, catalog | per-transaction + Stripe Tax fee per taxed transaction |
| AWS | S3 bucket for Terraform state, IAM OIDC role for CI | pennies |
| GitHub | repo, CI, drift workflow | free for public repos |
| PostHog | analytics (optional) | free tier |
| Vault (or any secret store) | dev and deploy secrets | self-hosted |
| Pirate Ship | discounted USPS/UPS labels (manual, no integration) | free |

Business side, before taking real money: a seller's permit in your home state
(California: CDTFA), and Stripe Tax registered for that state (section 6).

## 3. Clone and rebrand

```bash
git clone <this repo> <new-store> && cd <new-store>
rm -rf .git && git init        # fresh history; Simic's history is in this repo
mise install && bun install
```

Then work through this list. `grep -rniE 'simic|SIM-' src public scripts tests astro.config.mjs`
finds anything left over.

**Identity and URLs**
- `package.json` `name`/`description`, `wrangler.json` `name` (the Worker name).
- `astro.config.mjs` `site`.
- `src/consts.ts`: `SITE_TITLE`, `SITE_DESCRIPTION`, `FOUNDER_PLAYING_SINCE`,
  `TURNSTILE_SITE_KEY`. Set `STORE_CLOSED = false`.
- Email addresses: `contact@`, `orders@`, `noreply@` appear in
  `wrangler.json`, `src/lib/email/*`, `src/lib/alerts.ts`, `src/lib/contact.ts`,
  `src/pages/api/contact.ts`, `src/pages/api/webhook.ts` and the tests.
- Order number prefix `SIM-` (`src/lib/email/fromCheckoutSession.ts` and
  tests), browser storage keys `simic-cart` / `simic-checkout-session`
  (`src/components/CartProvider.tsx`, `CartDrawer.tsx`,
  `src/pages/checkout/success.astro`, `cancel.astro`).
- `scripts/cached-secret`: the cache dir name and the warning prefix.
- `mise.toml`: the Vault paths (`secret/<store>/...`).

**Content**
- Pages: `index`, `about`, `faq`, `shipping`, `privacy`, `terms`, `contact`,
  `checkout/success`, `checkout/cancel`, the category pages
  (`play-boosters`, `collector-boosters`) and `product/[slug].astro`
  (`BRAND_NAMES`, category labels, schema.org markup).
- `src/components/Footer.astro`, `Header.astro`, `MainPage.tsx` (section
  title, sort options, categories).
- `src/data/reviews.ts`: empty it.
- `public/`: `favicon.svg`, `logo.png`, `banner.webp`, `llms.txt`,
  `robots.txt`, `.well-known/security.txt`, `_redirects`. Delete
  `simic2026seo9x7y5z3w.txt` (a search-engine verification file).

**Catalog**
- `terraform/stripe/products.tf`: replace with your products (section 6).
- `terraform/stripe/shipping.tf`: your rates and the signature threshold.
- `gtins.json`, `slugs.json`: product identifiers the tests check.

**Infra identifiers**
- Every `backend "s3"` block: give each stack a new `key`
  (`<store>/stripe/terraform.tfstate` and so on).
- `terraform/cloudflare/variables.tf`: account ID; resource names/titles.
- `terraform/github-ci/main.tf`: `repo`, `stripe_state` prefix, role name.
  The GitHub OIDC provider is one per AWS account: if it already exists,
  replace the resource with a `data "aws_iam_openid_connect_provider"`.
- `.github/workflows/stripe-drift.yml`: `role-to-assume` ARN.

## 4. Secrets

Nothing secret lives in the repo or in `.env` files. Simic's layout in Vault
(kept after closing, so the store can come back):

| Vault path (`secret/<store>/…`) | Field | Used by |
|---|---|---|
| `stripe-live` | `secret_key` | `mise run tf:stripe`, `stripe:resend-webhooks`, set on the Worker |
| `stripe-test` | `secret_key` | local dev, `tf:stripe-sandbox`, `sandbox:order` (loaded by mise `[env]`) |
| `cloudflare` | `api_token` | `mise run tf:cloudflare` |
| `posthog` | `project_token`, `personal_api_key` | build (baked in), analytics queries |

Worker secrets (`bunx wrangler secret put <NAME>`):

| Name | Value |
|---|---|
| `STRIPE_SECRET_KEY` | live secret key (or a restricted key with the permissions below) |
| `STRIPE_WEBHOOK_SECRET` | the webhook endpoint's signing secret, `whsec_…` (section 6) |
| `TURNSTILE_SECRET_KEY` | optional, from `tf:cloudflare -- output -raw turnstile_secret_key` |

GitHub repository secrets:

| Name | Used by |
|---|---|
| `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID` | CI `bun run check` (wrangler dry run) |
| `STRIPE_DRIFT_API_KEY` | drift workflow: a Stripe **restricted** key with read-only access to what `terraform/stripe` manages (products, prices, shipping rates, webhook endpoints) |

The live Stripe key is never put in the shell environment or cached on disk:
only the mise tasks that need it fetch it, at run time.

## 5. Cloudflare

1. **(once, by hand)** Add the domain to Cloudflare (or register it there).
2. **(once, by hand)** Enable **Email Routing** on the zone and verify your
   personal inbox as a destination address. Add a routing rule
   `contact@<domain>` → your inbox. The `send_email` bindings can only send to
   verified destinations (the contact form, owner alerts) or, for
   `ORDER_EMAIL` with `remote: true`, from the allowed sender to customers.
   Set DMARC (`_dmarc` TXT `v=DMARC1; p=reject;`); Email Routing adds SPF and
   DKIM.
3. **(once, by hand)** Enable **Cloudflare Images** on the account (the
   adapter injects the `IMAGES` binding; without it product images 500).
4. **(once, by hand)** Create an API token for Terraform with *Workers KV
   Storage: Edit* and *Turnstile: Edit*, store it at `secret/<store>/cloudflare`.
   For deploys, use a separate token with *Workers Scripts: Edit*, *Workers
   Routes: Edit*, *Workers KV Storage: Edit*, *Account Settings: Read* and
   *User Details: Read*, and export it as `CLOUDFLARE_API_TOKEN`. (Simic's
   Vault token only had the first set, so deploys from a box without
   `wrangler login` failed with "No access to the specified service".)
5. `mise run tf:cloudflare -- init && mise run tf:cloudflare -- apply`, then
   copy `kv_namespace_id` / `kv_namespace_preview_id` into `wrangler.json`
   and, if you want the contact-form bot check, `turnstile_site_key` into
   `src/consts.ts` and the secret onto the Worker (Simic created the widget but
   never wired it).
6. First deploy (section 9), then **(once, by hand)** attach the domain to the
   Worker: Worker → Settings → Domains & Routes → Custom domain `<domain>`.
   Turn on *Always Use HTTPS*.

## 6. Stripe

**(once, by hand) Account**
- Activate the account under the business entity (EIN or SSN for a sole
  proprietorship). Statement descriptor, support email, website.
- Branding: icon, logo, colors (Checkout and receipts use them).
- Settings → Customer emails: turn on successful-payment receipts.
- Payment methods: the default configuration is fine (card, Link, Apple Pay,
  Cash App, Klarna, Amazon Pay). The webhook already handles delayed methods.

**(once, by hand) Stripe Tax**
- Settings → Tax: head office address, default tax code (`txcd_99999999`
  general tangible goods), default tax behavior *exclusive*.
- Add a **registration** for each state where you hold a seller's permit
  (your home state first). With no registration for a state, Stripe charges
  $0 there and reports `not_collecting`. That's correct below the state's
  economic-nexus threshold, so watch your volume per state.
- Checkout sessions are created with `automatic_tax: { enabled: true }` and
  shipping-address collection (`src/pages/api/create-checkout.ts`).
- Stripe Tax calculates tax; it does not file it. You file the returns
  yourself (CDTFA in California), using the Stripe Tax reports.

**Catalog (Terraform)**

Each product is a `stripe_product` + `stripe_price` pair. Copy an existing pair
in `products.tf` and change:

- `name`, `description`, `images` (upload images to Stripe Files and use the
  public link, or any HTTPS URL), `tax_code`.
- `metadata`: `catalogKey` (unique, also the price `lookup_key`), `slug`
  (URL), `category`, `gtin` (tests require one per active product),
  `sortOrder`, `quantity` (initial stock only; Terraform ignores it after
  creation).
- `stripe_price.unit_amount` in cents, `lookup_key` = the `catalogKey`.

Keep `prevent_destroy` on products (deleting one breaks old orders' links;
archive with `active = false` instead) and `create_before_destroy` +
`transfer_lookup_key` on prices (a price change creates the new price and moves
the lookup key in one step).

```bash
# first time only: init the backend and create the sandbox workspace
(cd terraform/stripe && terraform init && terraform workspace new sandbox && terraform workspace select default)
mise run tf:stripe-sandbox -- apply    # sandbox catalog for local dev
mise run tf:stripe -- apply            # live
```

Always apply to both. The sandbox is workspace `sandbox` in the same state
bucket; `TF_WORKSPACE` is pinned in each task so the live key can never pair
with sandbox state.

**Webhook endpoint** (`terraform/stripe/webhook.tf`)
- Set `url` to `https://<domain>/api/webhook/`. Keep the trailing slash: the
  site uses `trailingSlash: "always"`, and a 308 redirect drops POST bodies.
- `enabled_events` must list every event `src/pages/api/webhook.ts` handles.
  A missing `checkout.session.expired` once leaked stock on every abandoned
  checkout.
- On first apply the signing secret is in state. Put it on the Worker:
  ```bash
  mise run tf:stripe -- show -json \
    | jq -r '.values.root_module.resources[] | select(.type=="stripe_webhook_endpoint") | .values.secret' \
    | bunx wrangler secret put STRIPE_WEBHOOK_SECRET
  ```
  (Simic's endpoint was imported, so its state has no secret; it was copied
  from the dashboard once.) Changing `api_version` or `connect` replaces the
  endpoint and rotates the secret: plan the Worker secret update first.

**Shipping rates** (`terraform/stripe/shipping.tf`): each rate carries
`min_subtotal_cents` / `max_subtotal_cents` metadata, and checkout offers only
the rate that brackets the cart subtotal. Keep the thresholds equal so every
cart gets exactly one option.

## 7. Terraform state and the drift check

- **(once, by hand)** An S3 bucket with versioning and encryption for state
  (Simic shares one bucket across projects; each stack has its own `key`).
  Locking uses S3 lockfiles (`use_lockfile = true`), no DynamoDB.
- `mise run tf:github-ci -- apply` (uses your `~/.aws` credentials) creates the
  GitHub OIDC provider and a role that can only **read** the Stripe stack's
  state, and only from `refs/heads/main` (the repo is public, so pull requests
  from forks must never assume it). Put its ARN in `stripe-drift.yml`.
- The drift workflow runs `terraform plan` daily against live Stripe with the
  restricted key, and keeps one issue labeled `stripe-drift` open while live
  Stripe differs from the code (also when a change is committed but not yet
  applied), or one labeled `stripe-drift-error` while the check itself fails.
- GitHub disables scheduled workflows in public repos after 60 days without
  commits. If the drift issue goes quiet, check `gh workflow list` and
  `gh workflow enable stripe-drift.yml`.
- CI (`ci.yml`) runs lint, tests, `bun run check`, and offline
  `terraform fmt`/`validate` for every stack. Public repo, so GitHub-hosted
  runners are free; if the new store's repo is **private**, put CI on a
  self-hosted runner instead.

## 8. Analytics (PostHog)

Optional. Create a project, store its `phc_` token at
`secret/<store>/posthog` `project_token`. It's baked in at build time; the
deploy gate refuses to ship without it (delete that check in
`scripts/predeploy-check.mjs` if you skip analytics). Most "visitors" on a
small store are datacenter bots: filter by city before drawing conclusions.
Stripe's checkout sessions are the source of truth for orders.

## 9. First deploy and smoke test

```bash
vault login -method=oidc role=admin
mise run dev            # Worker on 127.0.0.1:8787 against the Stripe sandbox
mise run dev:webhooks   # second terminal: forwards sandbox webhooks
mise run sandbox:order  # places a paid sandbox order from the real catalog
curl 127.0.0.1:8787/cdn-cgi/handler/scheduled   # runs the shipped-email cron
```

Check the confirmation email (test mode sends only to `ORDER_EMAIL_DEV_TO`,
your git email), the owner alert, and stock going down and back up on expiry.

Deploy:

```bash
bunx wrangler secret put STRIPE_SECRET_KEY        # live key
bunx wrangler secret put STRIPE_WEBHOOK_SECRET
git push origin main
mise run deploy        # gate: clean tree, on main, HEAD == origin/main, lint, tests
```

Then attach the custom domain (section 5), send one real low-value order to
yourself, refund it, and check that stock comes back and the webhook shows no
failures in the Stripe dashboard.

## 10. Running the store day to day

- **New order:** you get a "New order" alert email. Find the payment in
  Stripe → Payments. The order number is `<PREFIX>-` + the last 8 characters
  of the PaymentIntent ID.
- **Ship:** buy the label in Pirate Ship (copy the address by hand, untick
  "email recipient"), insure it, add signature confirmation on big orders,
  photograph the packed box (chargeback evidence).
- **Shipped email:** add `tracking_number` (optional `carrier`, `shipped_on`,
  `signature_required`) to the payment's metadata. The cron emails the
  customer within 10 minutes and records `shipped_email_tracking`.
- **Restock:** edit `quantity` metadata on the product in the dashboard. It's
  the only dashboard edit that's safe; everything else goes through Terraform
  or the drift check flags it.
- **Price change / new product:** edit `products.tf`, apply to sandbox and
  live, commit, push.
- **Failed webhooks:** `mise run stripe:resend-webhooks -- --dry-run`, then
  without `--dry-run`.
- **Refunds:** a full refund of an unshipped order restocks automatically;
  shipped ones don't (you get an alert to review stock).

## 11. Gotchas we already paid for

- `trailingSlash: "always"` + a webhook URL without the slash = 308 on every
  Stripe POST and silently failing webhooks.
- Every event the webhook handles must be in `enabled_events`, or that code
  path never runs (stock leaked on abandoned checkouts until 2026-10-05).
- Reserve stock when the checkout session is created, not when it's paid, or
  two shoppers can buy the last unit.
- `@astrojs/cloudflare` v14 writes a `SESSION` KV binding with no ID into
  `dist/server/wrangler.json`; `scripts/patch-wrangler-deploy.mjs` strips it.
- Read bindings with `import { env } from "cloudflare:workers"`, not
  `Astro.locals.runtime.env`.
- Rebuild a cached `Response` before mutating its headers (mutating a cached
  one threw on every cached request).
- CSP with nonces: PostHog and Astro hydration scripts need the nonce;
  `client:idle` islands broke under a strict CSP until they got it.
- Stripe-hosted product photos are large: serve them through the Images
  binding as lossy WebP (`src/lib/optimizeProductImage.ts`).
- Keep the residential address out of the site, schema.org and `llms.txt`.
- The Stripe Node SDK has no "resend event" method: `stripe.rawRequest` does
  it (`scripts/resend-failed-webhooks.mjs`).
- A public repo's scheduled workflows stop after 60 days without commits.

## 12. Closing a store

What closing simic.systems took, from most to least reversible (2026-12-06):

1. Check live Stripe for open orders, disputes and balance.
2. Archive every product: `active = false` in `products.tf`, apply to live
   and sandbox. The storefront lists nothing and checkout refuses orders.
3. Set `STORE_CLOSED = true` in `src/consts.ts` and deploy: the home page
   shows a closed notice.
4. Expire each Stripe Tax registration (Settings → Tax → Registrations, or
   `POST /v1/tax/registrations/<id>` with `expires_at=now`).
5. Export the year's charges, payouts and tax data for the final sales-tax
   return and income tax. Close the seller's permit with the state.
6. Disable the drift workflow (`gh workflow disable stripe-drift.yml`) and
   delete the repo's GitHub secrets.
7. Turn off Email Routing (deletes the forwarding rules and the root MX, SPF
   and DKIM records) and the zone's Email Sending config (the `cf-bounce`
   records). Park the domain's mail: null MX (`MX 0 .`), `v=spf1 -all`, and
   keep DMARC `p=reject`.
8. Delete the Worker, its custom domain and routes, and the placeholder
   `AAAA 100::` record. Remove the search-engine verification TXT.
9. Delete the Stripe webhook endpoint (`count = 0` in `webhook.tf`, apply).
10. `terraform destroy` the `cloudflare` stack (KV namespaces) and the
    `github-ci` stack (the AWS OIDC provider and drift role).
11. Delete the analytics project, the drift check's restricted Stripe key,
    and archive the repo.
12. Last, after the ~120-day chargeback window: close the Stripe account.

Kept on purpose: the domain (auto-renews), the Vault secrets, the Terraform
state in S3 and this repo.

**To reopen**, roughly in reverse:

1. Unarchive the repo. `mise run tf:cloudflare -- apply` and copy the new KV
   IDs into `wrangler.json`; `mise run tf:github-ci -- apply`.
2. Enable Email Routing again, re-add the `contact@` rule, re-enable Email
   Sending for the zone, and delete the null MX and `v=spf1 -all` records.
3. Restore `count` and `prevent_destroy` in `webhook.tf`, apply, and put the
   new signing secret on the Worker. Put `STRIPE_SECRET_KEY` on it too
   (Vault `stripe-live`).
4. Set the products back to `active = true` (live and sandbox),
   `STORE_CLOSED = false`, restore the contact-page line in the closed notice
   if you keep it, then deploy and attach the custom domain (section 5).
5. Add a Stripe Tax registration, a new restricted key and the GitHub secrets
   (section 4), a new analytics project, and
   `gh workflow enable stripe-drift.yml`.
