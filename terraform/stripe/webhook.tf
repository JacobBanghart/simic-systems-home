# Every event src/pages/api/webhook.ts handles must be listed here. Missing
# checkout.session.expired (until 2026-10-05) silently leaked stock on every
# abandoned checkout, because reservations were never released.
#
# Replacing this resource rotates the signing secret and breaks
# STRIPE_WEBHOOK_SECRET in the Worker. api_version and connect force
# replacement, so leave them alone; if a plan ever says "must be replaced",
# stop and plan the secret rotation first.
# Production only: the sandbox workspace (local testing) receives events
# through `stripe listen` instead of a hosted endpoint.
#
# STORE CLOSED (2026-12-06): the endpoint is deleted (count = 0) because the
# Worker it pointed at is gone. To reopen, restore
# `count = terraform.workspace == "default" ? 1 : 0` and `prevent_destroy`,
# apply, then put the new signing secret on the Worker (NEW-STORE.md, section 6).
resource "stripe_webhook_endpoint" "storefront" {
  count = 0

  url         = "https://simic.systems/api/webhook/"
  description = "Simic Systems LLC Endpoint"
  api_version = "2025-11-17.clover"

  enabled_events = [
    "checkout.session.completed",
    "product.created",
    "product.deleted",
    "product.updated",
    "price.created",
    "price.deleted",
    "price.updated",
    "checkout.session.expired",
    "checkout.session.async_payment_succeeded",
    "checkout.session.async_payment_failed",
    "charge.refunded",
    "charge.dispute.created",
  ]

}

moved {
  from = stripe_webhook_endpoint.storefront
  to   = stripe_webhook_endpoint.storefront[0]
}
