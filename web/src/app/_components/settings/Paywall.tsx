// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useState } from "react";
import { callApi } from "../../_lib/api";
import { stripeManaged, useStrings } from "../../_lib/i18n";
import { getApp } from "../../_lib/store/account";
import { useAppState } from "../../_lib/store/useStore";
import { SHARE_STRINGS } from "../../_lib/share/strings";
import { closePaywall, type PaywallReason } from "../../_lib/ui/dialogs";
import { Modal, RichText } from "./Modal";
import styles from "./settings.module.css";

type Plan = "yearly" | "monthly";

/**
 * The paywall sheet (checklist B2, B6, §H2): shown when a free-plan limit is
 * reached, from a read-only board and from Settings. It can always be
 * dismissed. It says before the purchase what happens after cancelling:
 * nothing is deleted, the most recently edited boards stay editable and the
 * rest become read-only.
 *
 * Before the purchase it states: what is bought, the price charged per
 * period including VAT — for the yearly plan also per month — the trial's
 * length and the price after it, that it renews until cancelled and where to
 * cancel, with links to the Terms and the Privacy Policy. The buttons state
 * the payment obligation. Never rendered when billing is off.
 */
export function Paywall({ reason }: { reason: PaywallReason }) {
  const { lang, t } = useStrings();
  const { billing } = useAppState();
  const [plan, setPlan] = useState<Plan>("yearly");
  const [immediate, setImmediate] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (!billing?.billing_enabled) return null;
  // Altu sells directly only without Stripe Managed Payments; then the buyer
  // must ask for the subscription to start at once (checklist B4).
  const needsConsent = !stripeManaged();
  const trial = billing.trial_eligible;
  const max = billing.limits.max_canvases;

  const buy = async () => {
    setBusy(true);
    setError(null);
    const result = await callApi("/api/billing/stripe/checkout", { immediate_start: needsConsent ? immediate : undefined, lang, plan });
    if (typeof result.json.url === "string") {
      window.location.assign(result.json.url);
      return;
    }
    setBusy(false);
    if (result.error === "already_entitled" || result.error === "subscription_exists") {
      setError(t.alreadySubscribed);
      void getApp().account?.billing.refresh().catch(() => {});
    } else {
      setError(result.error === "offline" ? t.offline : t.notAvailable);
    }
  };

  const options: { name: string; note: string | null; plan: Plan; price: string }[] = [
    { name: t.yearly, note: trial ? t.trialNote : null, plan: "yearly", price: t.yearlyPrice },
    { name: t.monthly, note: null, plan: "monthly", price: t.monthlyPrice },
  ];

  return (
    <Modal closeLabel={t.notNow} onClose={closePaywall} testId="paywall" title={t.paywallTitle}>
      <p className={styles.text}>
        {reason === "sharing"
          ? SHARE_STRINGS[lang].paywallSharing
          : reason === "canvases" && max !== null
          ? t.paywallLimit(max)
          : reason === "bytes" && billing.limits.max_bytes !== null
            ? t.paywallBytes
            : t.paywallIntro}
      </p>
      {max !== null ? (
        <p className={styles.text} data-testid="paywall-after-cancel">
          {t.paywallAfterCancel(max)}
        </p>
      ) : null}
      <fieldset className={styles.plans}>
        {options.map((option) => (
          <label className={styles.plan} data-selected={plan === option.plan ? "" : undefined} key={option.plan}>
            <input checked={plan === option.plan} name="plan" onChange={() => setPlan(option.plan)} type="radio" value={option.plan} />
            <span className={styles.planName}>{option.name}</span>
            <span className={styles.planPrice}>{option.price}</span>
            {option.note ? <span className={styles.planNote}>{option.note}</span> : null}
          </label>
        ))}
      </fieldset>
      {needsConsent ? (
        <label className={styles.check}>
          <input checked={immediate} data-testid="immediate-start" onChange={(event) => setImmediate(event.target.checked)} type="checkbox" />
          <span>{t.immediateStart}</span>
        </label>
      ) : null}
      {error ? (
        <p className={styles.error} role="alert">
          {error}
        </p>
      ) : null}
      <button
        className={`${styles.primary} ${styles.cta}`}
        data-testid="paywall-buy"
        disabled={busy || (needsConsent && !immediate)}
        onClick={() => void buy()}
        type="button"
      >
        {busy ? t.opening : plan === "monthly" ? t.monthlyButton : trial ? t.trialButton : t.yearlyButton}
      </button>
      <p className={styles.small}>
        {t.underButton} <RichText lang={lang} parts={t.paywallLegal} />
      </p>
      <div className={styles.row}>
        <button className={styles.button} onClick={closePaywall} type="button">
          {t.notNow}
        </button>
      </div>
    </Modal>
  );
}
