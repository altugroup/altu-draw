-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- billing_consents: evidence that the withdrawal information was shown
-- before a purchase (plain Stripe, Altu as the seller).
--
-- Each checkout stores a row of kind `withdrawal_info` beside the
-- `immediate_start` one: `version` names the information that was shown
-- (WITHDRAWAL_INFO_VERSION in web/src/server/stripe/withdrawal-info.ts),
-- `details` says in which language, for which plan and on which surface,
-- `reference` is the Checkout Session id and `created_at` the time. If the
-- information was not given, the withdrawal period is extended by up to
-- twelve months, so this row is what shows that it was.
--
-- `details` holds identifiers and codes only: never an email, never text a
-- person typed. Row level security and the grants are unchanged: the
-- service role only (migration 20261202000400_billing.sql).

alter table public.billing_consents
  add column version text,
  add column details jsonb not null default '{}';

alter table public.billing_consents
  drop constraint billing_consents_kind_check;

alter table public.billing_consents
  add constraint billing_consents_kind_check
    check (kind in ('immediate_start', 'withdrawal', 'withdrawal_info')),
  add constraint billing_consents_details_check
    check (jsonb_typeof(details) = 'object'),
  -- What was shown is only evidence when it says which version it was.
  add constraint billing_consents_withdrawal_info_check
    check (kind <> 'withdrawal_info' or (version is not null and version <> ''));
