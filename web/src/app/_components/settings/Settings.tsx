// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { callApi } from "../../_lib/api";
import { downloadExport, type ExportProgress } from "../../_lib/export/exportAccount";
import { isHosted, legalLinks, stripeManaged, useStrings, type Lang, type Strings } from "../../_lib/i18n";
import { importLayoutStore } from "../../_lib/board/importLayoutSetting";
import { resetColourPrefs } from "../../_lib/colours";
import { getApp } from "../../_lib/store/account";
import { AUTH_PROVIDERS, type Confirmation } from "../../_lib/store/auth";
import { isAppleRelay, signInMethods, type Identity, type SignInMethod } from "../../_lib/store/oauth";
import type { BillingState } from "../../_lib/store/remote";
import { useAppState } from "../../_lib/store/useStore";
import { closeSettings, openPaywall, openSettings, type SettingsSection } from "../../_lib/ui/dialogs";
import { SOURCE_URL } from "../AccountButton";
import { ProviderButton } from "../ProviderButton";
import { DeleteShared } from "../share/DeleteShared";
import { BlockedUsers } from "../share/Safety";
import { NameOthersSee } from "../share/ShareBits";
import { CodeField, Modal } from "./Modal";
import styles from "./settings.module.css";

/**
 * Settings: Account (email, sign-in methods, change email, delete account), Export,
 * Imports (page layout, kept on this device), Subscription (plan, seller, renewal, Manage, Withdraw from contract) and
 * About. The labels are the ones the legal texts refer to
 * ("Settings → Account → Delete account", "Settings → Export",
 * "Settings → Subscription"), so they change only together with those.
 *
 * Nothing about buying is shown when billing is off (a self-hosted copy).
 */
export function Settings({ section }: { section: SettingsSection }) {
  const { lang, t } = useStrings();
  const { billing, user } = useAppState();
  const email = user?.email ?? "";
  const identities = useIdentities();

  useEffect(() => {
    // The plan may have changed elsewhere (bought on the iPad, a checkout that just finished).
    void getApp().account?.billing.refresh().catch(() => {});
  }, []);

  if (section === "delete") {
    return (
      <Modal closeLabel={t.close} onClose={closeSettings} testId="delete-account" title={t.deleteTitle}>
        <DeleteAccount billing={billing} email={email} identities={identities} t={t} />
      </Modal>
    );
  }

  const links = legalLinks(lang);
  // Said only for an account that uses Apple or Google: one made by emailed
  // code has nothing to list beyond the address above.
  const methods = signInMethods(identities ?? [], email);
  const providers = methods.filter((method) => method.kind !== "email");
  return (
    <Modal closeLabel={t.close} onClose={closeSettings} testId="settings" title={t.settings}>
      <section className={styles.section} data-section="account">
        <h3 className={styles.sectionTitle}>{t.account}</h3>
        <p className={styles.text}>
          {t.signedInAs} <strong data-testid="settings-email">{email}</strong>
        </p>
        {providers.length > 0 ? (
          <p className={styles.text} data-testid="sign-in-methods">
            {t.signInMethods}: {methods.map((method) => methodLabel(method, t)).join(" · ")}
          </p>
        ) : null}
        {isAppleRelay(email) ? (
          <p className={styles.text} data-testid="relay-note">
            {t.relayNote}
          </p>
        ) : null}
        <NameOthersSee />
        <BlockedUsers />
        <ChangeEmail t={t} />
        {providers.length > 0 ? (
          <p className={styles.text} data-testid="change-email-hint">
            {isAppleRelay(email) ? t.changeEmailRelay : t.changeEmailProvider(providers.map((method) => methodName(method, t)).join(lang === "sv" ? " och " : " and "))}
          </p>
        ) : null}
        <button className={styles.dangerLink} data-testid="delete-account-open" onClick={() => openSettings("delete")} type="button">
          {t.deleteAccount}
        </button>
      </section>

      <section className={styles.section} data-section="export">
        <h3 className={styles.sectionTitle}>{t.export}</h3>
        <ExportPanel t={t} />
      </section>

      <section className={styles.section} data-section="imports">
        <h3 className={styles.sectionTitle}>{t.imports}</h3>
        <ImportLayoutChoice t={t} />
      </section>

      <section className={styles.section} data-section="colours">
        <h3 className={styles.sectionTitle}>{t.colours}</h3>
        <ResetColours t={t} />
      </section>

      {billing?.billing_enabled ? (
        <section className={styles.section} data-section="subscription">
          <h3 className={styles.sectionTitle}>{t.subscription}</h3>
          <Subscription billing={billing} email={email} lang={lang} t={t} />
        </section>
      ) : null}

      <section className={styles.section} data-section="about">
        <h3 className={styles.sectionTitle}>{t.about}</h3>
        <p className={styles.links}>
          {links.terms ? <a href={links.terms}>{t.terms}</a> : null}
          {links.privacy ? <a href={links.privacy}>{t.privacy}</a> : null}
          {links.cookies ? <a href={links.cookies}>{t.cookies}</a> : null}
          {links.support ? <a href={links.support}>{t.support}</a> : null}
          {isHosted() ? <a href={lang === "sv" ? "/sv/open-source" : "/open-source"}>Open source</a> : null}
          <a href={SOURCE_URL} rel="noreferrer" target="_blank">
            {t.sourceCode}
          </a>
        </p>
      </section>
    </Modal>
  );
}

/** "Reset colours to defaults" (spec §9.3): the six quick colours, no custom ones, on every device. */
function ResetColours({ t }: { t: Strings }) {
  const [done, setDone] = useState(false);
  return (
    <>
      <p className={styles.small}>{t.coloursNote}</p>
      <div className={styles.row}>
        <button
          className={styles.button}
          data-testid="settings-reset-colours"
          onClick={() => {
            resetColourPrefs();
            setDone(true);
          }}
          type="button"
        >
          {t.coloursReset}
        </button>
      </div>
      {done ? (
        <p className={styles.small} data-testid="settings-reset-colours-done" role="status">
          {t.coloursResetDone}
        </p>
      ) : null}
    </>
  );
}

/** The page layout for imports (spec §10.3), kept on this device; the board asks once before it is set. */
function ImportLayoutChoice({ t }: { t: Strings }) {
  const { layout } = useSyncExternalStore(importLayoutStore.subscribe, importLayoutStore.getSnapshot, importLayoutStore.getServerSnapshot);
  useEffect(() => importLayoutStore.hydrate(), []);
  return (
    <>
      <div className={styles.row} role="group" aria-label={t.pageLayout}>
        <span className={styles.text}>{t.pageLayout}</span>
        {(["horizontal", "vertical"] as const).map((choice) => (
          <button
            aria-pressed={layout === choice}
            className={layout === choice ? styles.primary : styles.button}
            data-testid={`settings-layout-${choice}`}
            key={choice}
            onClick={() => importLayoutStore.set(choice)}
            type="button"
          >
            {choice === "horizontal" ? t.pageLayoutHorizontal : t.pageLayoutVertical}
          </button>
        ))}
      </div>
      <p className={styles.small}>{t.pageLayoutNote}</p>
    </>
  );
}

/**
 * The ways the account signs in, as the Auth server lists them: `undefined`
 * while asking, `null` when it could not be asked.
 */
function useIdentities(): Identity[] | null | undefined {
  const [identities, setIdentities] = useState<Identity[] | null | undefined>(undefined);
  useEffect(() => {
    let live = true;
    void getApp()
      .auth.identities()
      .catch(() => null)
      .then((found) => {
        if (live) setIdentities(found);
      });
    return () => {
      live = false;
    };
  }, []);
  return identities;
}

const methodName = (method: SignInMethod, t: Strings) => (method.kind === "apple" ? t.methodApple : method.kind === "google" ? t.methodGoogle : t.methodEmail);
/** "Email code", "Apple (x@privaterelay.appleid.com)": a provider is named with the address it knows the account by. */
const methodLabel = (method: SignInMethod, t: Strings) =>
  method.kind !== "email" && method.address ? `${methodName(method, t)} (${method.address})` : methodName(method, t);

const authProblem = (message: string, t: Strings) =>
  /expired|invalid/i.test(message)
    ? t.wrongCode
    : /rate limit|security purposes|too many/i.test(message)
      ? t.tooMany
      : /fetch|network|load failed/i.test(message)
        ? t.offline
        : message;

// ── Account: change email ───────────────────────────────────────────────

function ChangeEmail({ t }: { t: Strings }) {
  const [step, setStep] = useState<"closed" | "email" | "code" | "done">("closed");
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const address = email.trim();

  const run = async (work: () => Promise<string | null>, next: "code" | "done") => {
    setBusy(true);
    setError(null);
    const problem = await work();
    setBusy(false);
    if (problem) setError(authProblem(problem, t));
    else setStep(next);
  };

  if (step === "closed" || step === "done") {
    return (
      <>
        {step === "done" ? <p className={styles.ok}>{t.emailChanged}</p> : null}
        <div className={styles.row}>
          <button className={styles.button} data-testid="change-email-open" onClick={() => setStep("email")} type="button">
            {t.changeEmail}
          </button>
        </div>
      </>
    );
  }

  return (
    <form
      className={styles.section}
      onSubmit={(event) => {
        event.preventDefault();
        if (busy) return;
        if (step === "email" && address) void run(() => getApp().auth.requestEmailChange(address), "code");
        if (step === "code" && code.length === 6) void run(() => getApp().auth.confirmEmailChange(address, code), "done");
      }}
    >
      {step === "email" ? (
        <label className={styles.label}>
          {t.newEmail}
          <input
            autoComplete="email"
            autoFocus
            className={styles.input}
            inputMode="email"
            name="new-email"
            onChange={(event) => setEmail(event.target.value)}
            required
            type="email"
            value={email}
          />
        </label>
      ) : (
        <>
          <p className={styles.text}>{t.changeEmailCodeSent(address)}</p>
          <CodeField label={t.code} onChange={setCode} value={code} />
        </>
      )}
      {error ? (
        <p className={styles.error} role="alert">
          {error}
        </p>
      ) : null}
      <div className={styles.row}>
        <button className={styles.primary} disabled={busy || (step === "email" ? !address : code.length !== 6)} type="submit">
          {step === "email" ? (busy ? t.sending : t.sendCode) : t.confirm}
        </button>
        <button className={styles.button} disabled={busy} onClick={() => setStep("closed")} type="button">
          {t.cancel}
        </button>
      </div>
    </form>
  );
}

// ── Export ──────────────────────────────────────────────────────────────

function ExportPanel({ t }: { t: Strings }) {
  const [progress, setProgress] = useState<ExportProgress | null>(null);
  const [result, setResult] = useState<"done" | "failed" | null>(null);

  const run = async () => {
    const account = getApp().account;
    if (!account) return;
    setResult(null);
    setProgress({ done: 0, total: 1 });
    try {
      // The open board's last changes are part of the export.
      account.boards.saveNow(false);
      await downloadExport(account, setProgress);
      setResult("done");
    } catch (error) {
      console.error("[export]", error);
      setResult("failed");
    }
    setProgress(null);
  };

  return (
    <>
      <p className={styles.text}>{t.exportText}</p>
      <div className={styles.row}>
        <button className={styles.button} data-testid="export-run" disabled={progress !== null} onClick={() => void run()} type="button">
          {progress ? t.exportWorking(progress.done, progress.total) : t.exportButton}
        </button>
      </div>
      {result === "done" ? (
        <p className={styles.ok} data-testid="export-done">
          {t.exportDone}
        </p>
      ) : null}
      {result === "failed" ? (
        <p className={styles.error} role="alert">
          {t.exportFailed}
        </p>
      ) : null}
    </>
  );
}

// ── Subscription ────────────────────────────────────────────────────────

const APPLE_MANAGE = "https://apps.apple.com/account/subscriptions";
const APPLE_REFUND = "https://reportaproblem.apple.com";

const planName = (billing: BillingState, t: Strings) =>
  billing.source === "manual"
    ? t.planManual
    : /year/i.test(billing.product_id ?? "")
      ? t.planYearly
      : /month/i.test(billing.product_id ?? "")
        ? t.planMonthly
        : t.planManual;

function Subscription({ billing, email, lang, t }: { billing: BillingState; email: string; lang: Lang; t: Strings }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [withdrawing, setWithdrawing] = useState(false);

  // A subscription the account has or had; null on the free plan from the start.
  const source = billing.source;
  const current = billing.status === "active" || billing.status === "grace" || billing.status === "billing_retry";

  if (!source || (!current && !billing.entitled)) {
    const max = billing.limits.max_canvases;
    return (
      <>
        <dl className={styles.facts}>
          <dt>{t.plan}</dt>
          <dd data-testid="plan-name">{t.planFree}</dd>
        </dl>
        {source ? <p className={styles.text} data-testid="status-ended">{max !== null ? t.statusEnded(max) : t.statusEndedNoLimit}</p> : null}
        {max !== null ? <p className={styles.text}>{t.freeUsage(billing.usage.canvases, max)}</p> : null}
        <div className={styles.row}>
          <button className={styles.primary} data-testid="upgrade" onClick={() => openPaywall("settings")} type="button">
            {t.upgrade}
          </button>
        </div>
      </>
    );
  }

  const date = billing.period_end
    ? new Date(billing.period_end).toLocaleDateString(lang === "sv" ? "sv-SE" : "en-GB", { day: "numeric", month: "long", year: "numeric" })
    : null;
  // Who sold it decides where managing and withdrawing happen (checklist B1).
  const seller = source === "apple" ? "apple" : source === "manual" ? "manual" : stripeManaged() ? "link" : "altu";

  const portal = async () => {
    setBusy(true);
    setError(null);
    const result = await callApi("/api/billing/stripe/portal");
    if (typeof result.json.url === "string") {
      window.location.assign(result.json.url);
      return;
    }
    setBusy(false);
    setError(result.error === "offline" ? t.offline : t.notAvailable);
  };

  return (
    <>
      <dl className={styles.facts}>
        <dt>{t.plan}</dt>
        <dd data-testid="plan-name">{planName(billing, t)}</dd>
        <dt>{t.seller}</dt>
        <dd data-testid="plan-seller">
          {seller === "apple" ? t.sellerApple : seller === "link" ? t.sellerLink : seller === "altu" ? t.sellerAltu : t.sellerManual}
        </dd>
        {date ? (
          <>
            <dt>{billing.will_renew ? t.renews : t.ends}</dt>
            <dd data-testid="plan-date">{date}</dd>
          </>
        ) : null}
      </dl>
      {billing.status === "grace" ? <p className={styles.text}>{t.statusGrace}</p> : null}
      {billing.status === "billing_retry" ? <p className={styles.text}>{t.statusRetry}</p> : null}
      {seller === "apple" ? <p className={styles.text}>{t.helperApple}</p> : null}
      {seller === "link" ? <p className={styles.text}>{t.helperLink}</p> : null}
      {error ? (
        <p className={styles.error} role="alert">
          {error}
        </p>
      ) : null}
      {seller === "manual" ? null : seller === "apple" ? (
        <div className={styles.row}>
          <a className={styles.button} data-testid="manage-subscription" href={APPLE_MANAGE} rel="noreferrer" target="_blank" title={t.manageInAppStore}>
            {t.manageSubscription}
          </a>
          <a className={styles.button} data-testid="withdraw" href={APPLE_REFUND} rel="noreferrer" target="_blank" title={t.appleReportProblem}>
            {t.withdrawFromContract}
          </a>
        </div>
      ) : (
        <div className={styles.row}>
          <button className={styles.button} data-testid="manage-subscription" disabled={busy} onClick={() => void portal()} type="button">
            {t.manageSubscription}
          </button>
          {seller === "link" ? (
            // Link is the seller: withdrawal is made with Link, reached through the same portal.
            <button className={styles.button} data-testid="withdraw" disabled={busy} onClick={() => void portal()} type="button">
              {t.withdrawFromContract}
            </button>
          ) : (
            <button className={styles.button} data-testid="withdraw" disabled={busy} onClick={() => setWithdrawing(true)} type="button">
              {t.withdrawHere}
            </button>
          )}
        </div>
      )}
      {withdrawing ? <Withdraw email={email} lang={lang} onClose={() => setWithdrawing(false)} plan={planName(billing, t)} t={t} /> : null}
    </>
  );
}

/**
 * The statutory withdrawal function for when Altu is the seller (checklist
 * B3): the contract and the account are shown, one explicit button confirms,
 * and a receipt with the date and time is emailed at once.
 */
function Withdraw({ email, lang, onClose, plan, t }: { email: string; lang: Lang; onClose: () => void; plan: string; t: Strings }) {
  const [state, setState] = useState<"loading" | "eligible" | "late" | "done" | "error">("loading");
  const [deadline, setDeadline] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let live = true;
    void callApi("/api/billing/stripe/withdraw", {}).then((result) => {
      if (!live) return;
      if (result.error === "already_withdrawn") setState("done");
      else if (result.error === "too_late" || result.json.eligible === false) setState("late");
      else if (result.error) setState("error");
      else {
        // `last_day` is the last calendar day in Stockholm (YYYY-MM-DD): shown
        // as that date wherever the browser is. `deadline` is the instant after it.
        const day = /^\d{4}-\d{2}-\d{2}$/.test(String(result.json.last_day)) ? `${result.json.last_day}T12:00:00Z` : String(result.json.deadline);
        setDeadline(
          new Date(day).toLocaleDateString(lang === "sv" ? "sv-SE" : "en-GB", { day: "numeric", month: "long", timeZone: "UTC", year: "numeric" })
        );
        setState("eligible");
      }
    });
    return () => {
      live = false;
    };
  }, [lang]);

  const confirm = async () => {
    setBusy(true);
    const result = await callApi("/api/billing/stripe/withdraw", { confirm: true, email, lang });
    setBusy(false);
    if (result.error && result.error !== "already_withdrawn") setState(result.error === "too_late" ? "late" : "error");
    else {
      setState("done");
      void getApp().account?.billing.refresh().catch(() => {});
    }
  };

  return (
    <div className={styles.section} data-testid="withdraw-panel">
      {state === "eligible" ? <p className={styles.text}>{t.withdrawExplain(email, plan, deadline)}</p> : null}
      {state === "late" ? <p className={styles.text}>{t.withdrawTooLate}</p> : null}
      {state === "done" ? <p className={styles.ok}>{t.withdrawDone}</p> : null}
      {state === "error" ? (
        <p className={styles.error} role="alert">
          {t.notAvailable}
        </p>
      ) : null}
      <div className={styles.row}>
        {state === "eligible" ? (
          <button className={styles.danger} data-testid="withdraw-confirm" disabled={busy} onClick={() => void confirm()} type="button">
            {t.confirmWithdrawal}
          </button>
        ) : null}
        <button className={styles.button} disabled={busy} onClick={onClose} type="button">
          {state === "done" ? t.close : t.cancel}
        </button>
      </div>
    </div>
  );
}

// ── Delete account ──────────────────────────────────────────────────────

/**
 * Delete account (checklist A2, §H4): the warning, then a code sent to the
 * account's own address proves it is the owner asking, then the server
 * erases the files, the rows and the account, and this device is wiped.
 *
 * An account that uses Sign in with Apple proves it with Apple instead
 * (where this deployment offers Apple): the page leaves for Apple and comes
 * back with a fresh session and Apple's token of it, which the deletion
 * hands to the server to revoke at Apple (Apple's rule for apps that offer
 * Sign in with Apple). The token is held in memory until then, never stored.
 */
function DeleteAccount({
  billing,
  email,
  identities,
  t,
}: {
  billing: BillingState | null;
  email: string;
  identities: Identity[] | null | undefined;
  t: Strings;
}) {
  // Back from Apple: how the confirmation went.
  const [confirmation, setConfirmation] = useState<Confirmation | null>(() => getApp().auth.confirmation);
  const confirmed = confirmation?.outcome === "confirmed";
  useEffect(() => {
    getApp().auth.confirmation = null;
  }, []);
  const usesApple = identities?.some((identity) => identity.provider === "apple") ?? false;
  const withApple = usesApple && AUTH_PROVIDERS.includes("apple");
  const [leaving, setLeaving] = useState(false);
  const [step, setStep] = useState<"warn" | "code">(confirmed ? "code" : "warn");
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(
    confirmation?.outcome === "other-account"
      ? t.signInOtherAccount
      : confirmation?.outcome === "failed"
        ? t.signInFailed("Apple")
        : confirmation?.outcome === "offline"
          ? t.offline
          : null
  );
  // Known from the plan, or learned from the server when it refuses.
  const [apple, setApple] = useState(
    billing?.source === "apple" && (billing.status === "active" || billing.status === "grace" || billing.status === "billing_retry")
  );

  const send = async () => {
    setBusy(true);
    setError(null);
    const problem = await getApp().auth.sendReauthCode();
    setBusy(false);
    if (problem) setError(authProblem(problem, t));
    else {
      setCode("");
      setStep("code");
    }
  };

  // Apple out of reach during the deletion: the first time, try again; the second, the person may delete anyway (GDPR art. 17).
  const [appleFailures, setAppleFailures] = useState(0);
  const erase = async (skipAppleRevoke = false) => {
    setBusy(true);
    setError(null);
    const app = getApp();
    // A code already used a moment ago (the Apple warning came in between) is not asked for twice.
    const problem = code ? await app.auth.verifyCode(email, code) : null;
    if (problem) {
      setBusy(false);
      setError(authProblem(problem, t));
      return;
    }
    setCode("");
    const token = confirmation?.appleToken;
    const result = await callApi("/api/account/delete", {
      acknowledge_apple: apple,
      confirm: true,
      ...(token ? { apple: { client: "web", ...token } } : {}),
      ...(skipAppleRevoke ? { skip_apple_revoke: true } : {}),
    });
    if (result.json.deleted === true) {
      await app.accountDeleted();
      closeSettings();
      return;
    }
    setBusy(false);
    if (result.error === "apple_subscription_active") {
      // The warning is shown; pressing delete again goes through.
      setApple(true);
      setVerified(true);
    } else if (result.json.step === "apple") {
      // Apple could not be reached; nothing was deleted. Apple's token was not used up, so the same press tries again.
      setVerified(true);
      setAppleFailures((count) => count + 1);
    } else if (result.error === "reauth_required") {
      // Too long ago: confirm again.
      setVerified(false);
      setConfirmation(null);
      setStep("warn");
      setError(t.wrongCode);
    } else {
      setError(result.error === "offline" ? t.offline : t.notAvailable);
      setVerified(true);
    }
  };
  const [verified, setVerified] = useState(confirmed);

  /** Off to Apple; the page comes back here with the dialog open again. */
  const confirmWithApple = () => {
    setError(null);
    setLeaving(true);
    const problem = getApp().auth.startProvider("apple", "delete");
    if (problem) {
      setLeaving(false);
      setError(problem);
    }
  };

  return (
    <>
      <p className={styles.text}>{t.deleteText}</p>
      <DeleteShared />
      {apple ? (
        <p className={styles.error} data-testid="delete-apple-warning">
          {t.deleteApple}
        </p>
      ) : null}
      {step === "warn" && withApple ? (
        <p className={styles.text} data-testid="delete-apple-step">
          {t.deleteAppleStep}
        </p>
      ) : null}
      {usesApple && !withApple ? (
        <p className={styles.text} data-testid="delete-apple-manual">
          {t.deleteAppleManual}
        </p>
      ) : null}
      {step === "code" && confirmed ? (
        <p className={styles.ok} data-testid="delete-apple-ready">
          {t.deleteAppleReady}
        </p>
      ) : step === "code" ? (
        <>
          <p className={styles.text}>{t.deleteCodeStep(email)}</p>
          {verified ? null : <CodeField label={t.code} onChange={setCode} value={code} />}
        </>
      ) : null}
      {appleFailures === 1 ? (
        <p className={styles.error} data-testid="delete-apple-retry" role="alert">
          {t.deleteAppleRetry}
        </p>
      ) : appleFailures >= 2 ? (
        <p className={styles.error} data-testid="delete-apple-unreachable" role="alert">
          {t.deleteAppleUnreachable}
        </p>
      ) : null}
      {error ? (
        <p className={styles.error} role="alert">
          {error}
        </p>
      ) : null}
      <div className={styles.row}>
        {step === "warn" ? (
          <>
            <button className={styles.button} data-testid="delete-export-first" disabled={busy} onClick={() => openSettings("export")} type="button">
              {t.deleteExportFirst}
            </button>
            {withApple ? (
              <ProviderButton disabled={busy || leaving} label={t.continueApple} onClick={confirmWithApple} provider="apple" testId="delete-apple" />
            ) : (
              // Which way to confirm is known once the account's sign-in methods are.
              <button className={styles.danger} data-testid="delete-send-code" disabled={busy || identities === undefined} onClick={() => void send()} type="button">
                {busy ? t.sending : t.sendCode}
              </button>
            )}
          </>
        ) : (
          <button
            className={styles.danger}
            data-testid="delete-confirm"
            disabled={busy || (!verified && code.length !== 6)}
            onClick={() => void erase()}
            type="button"
          >
            {busy ? t.deleting : t.deleteConfirm}
          </button>
        )}
        {step === "code" && appleFailures >= 2 ? (
          <button className={styles.danger} data-testid="delete-anyway" disabled={busy} onClick={() => void erase(true)} type="button">
            {t.deleteAnyway}
          </button>
        ) : null}
        <button className={styles.button} disabled={busy} onClick={() => openSettings("account")} type="button">
          {t.cancel}
        </button>
      </div>
    </>
  );
}
