// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The version of the withdrawal information shown before purchase when Altu
 * is the seller: the right to withdraw within 14 days, how to do it (the
 * "Withdraw from contract here" function and the form in Terms, Appendix A)
 * and what is paid for when an immediate start was asked for.
 *
 * Bump it (to the date of the change) whenever that information changes in
 * substance, in the app or in the Terms. Each checkout stores it in
 * `billing_consents` (kind `withdrawal_info`), which is the evidence of what
 * the customer was shown: information that was not given extends the
 * withdrawal period by up to twelve months.
 *
 * No `server-only` marker: the client imports this constant too, so it can
 * state which version it showed (`withdrawal_info_version` in the checkout
 * body).
 */
export const WITHDRAWAL_INFO_VERSION = "2026-12-02";
