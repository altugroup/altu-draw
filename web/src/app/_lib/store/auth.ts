// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  authorizeUrl,
  challengeOf,
  createVerifier,
  parseCallback,
  parseProviders,
  readPending,
  subjectOf,
  withoutCallback,
  type Callback,
  type Identity,
  type Pending,
  type Provider,
} from "./oauth";
import { SUPABASE_ANON_KEY, SUPABASE_URL, supabase } from "./supabase";

/**
 * Sign-in (docs/PLAN.md §5 "Accounts"): Supabase Auth with a one-time code
 * sent by email and typed into the app. Where the deployment says so
 * (NEXT_PUBLIC_AUTH_PROVIDERS), also Sign in with Apple and with Google:
 * a redirect to the Auth server and back, with PKCE (oauth.ts).
 *
 * The app needs an account: everything is stored per account. Once signed
 * in, the device remembers who (`altu-draw.user` in localStorage), so the
 * app opens — on this device's copy — after a reload with no network, when
 * supabase-js cannot refresh its token and reports no session yet. Only a
 * real sign-out ends that: the user's own, or the server ending the session.
 */

export type SessionUser = { email: string; id: string };

/** The providers this deployment offers beside the emailed code. None unless configured. */
export const AUTH_PROVIDERS: readonly Provider[] = parseProviders(process.env.NEXT_PUBLIC_AUTH_PROVIDERS);

/** A provider sign-in that did not work, said once on the sign-in page. */
export type SignInProblem = { kind: "failed" | "offline"; provider: Provider };

/**
 * How confirming an account deletion with a provider went. `appleToken` is
 * Apple's own token of that sign-in: the deletion hands it to the server,
 * which revokes it at Apple. It is kept in memory only and never stored.
 */
export type Confirmation = {
  appleToken: { access_token?: string; refresh_token?: string } | null;
  outcome: "confirmed" | "cancelled" | "failed" | "offline" | "other-account";
  provider: Provider;
};

export type AuthState = {
  /** The server ended the session (it expired or was revoked). */
  ended: boolean;
  /** A provider sign-in that did not work. */
  problem: SignInProblem | null;
  /** Whether the first look at stored sessions has happened. */
  ready: boolean;
  user: SessionUser | null;
};

const USER_KEY = "altu-draw.user";
/** The provider sign-in this tab left for (sessionStorage: this tab only, gone when it closes). */
export const PENDING_KEY = "altu-draw.oauth";

function remembered(): SessionUser | null {
  try {
    const raw = window.localStorage.getItem(USER_KEY);
    const value = raw ? (JSON.parse(raw) as Partial<SessionUser>) : null;
    return value && typeof value.id === "string" && typeof value.email === "string"
      ? { email: value.email, id: value.id }
      : null;
  } catch {
    return null;
  }
}

function remember(user: SessionUser | null) {
  try {
    if (user) window.localStorage.setItem(USER_KEY, JSON.stringify(user));
    else window.localStorage.removeItem(USER_KEY);
  } catch {
    // Blocked storage: the sign-in lasts until the tab closes.
  }
}

/** The provider sign-in this tab is coming back from, if the address and the tab agree that there is one. */
function takeReturn(): { callback: Exclude<Callback, { kind: "none" }>; pending: Pending } | null {
  let pending: Pending | null = null;
  try {
    pending = readPending(window.sessionStorage.getItem(PENDING_KEY), Date.now());
    // One use: whatever the address says, the verifier does not stay.
    window.sessionStorage.removeItem(PENDING_KEY);
  } catch {
    return null;
  }
  const callback = parseCallback(window.location.href);
  // A code this tab did not ask for is not used, and the address is left alone.
  if (!pending || callback.kind === "none") return null;
  const clean = withoutCallback(window.location.href);
  // After this turn: the page may still be rendering for the first time.
  setTimeout(() => window.history.replaceState(window.history.state, "", clean), 0);
  return { callback, pending };
}

export class Auth {
  state: AuthState = { ended: false, problem: null, ready: false, user: null };
  /** The current access token, for requests made without supabase-js. */
  accessToken: string | null = null;
  /** How confirming a deletion with a provider went, until Settings has read it. Memory only. */
  confirmation: Confirmation | null = null;
  private signingOut = false;
  private readonly listeners = new Set<() => void>();

  start() {
    const returned = takeReturn();
    // While the code is exchanged, neither the sign-in page nor the app shows.
    this.set({ ended: false, problem: null, ready: returned === null, user: remembered() });
    supabase().auth.onAuthStateChange((event, session) => {
      this.accessToken = session?.access_token ?? null;
      if (session?.user) {
        const user = { email: session.user.email ?? "", id: session.user.id };
        remember(user);
        if (this.state.user?.id !== user.id || this.state.user.email !== user.email || this.state.ended) {
          this.set({ ended: false, problem: null, ready: this.state.ready, user });
        } else {
          this.notify();
        }
      } else if (event === "SIGNED_OUT") {
        // Not ours: the session expired or was revoked. The account's data
        // stays on the device for when the same person signs in again.
        const ended = !this.signingOut && this.state.user !== null;
        remember(null);
        this.set({ ended, problem: this.state.problem, ready: this.state.ready, user: null });
      }
      // INITIAL_SESSION without a session (offline, token not refreshed yet):
      // the remembered user stands.
    });
    if (returned) void this.finishProvider(returned.pending, returned.callback);
  }

  // ── Sign in with Apple / Google ───────────────────────────────────────

  /**
   * Leave for a provider: make a verifier, keep it in this tab, and send the
   * browser to the Auth server, which sends it on. Comes back to this same
   * address. Returns a problem only when the tab cannot keep the verifier.
   */
  startProvider(provider: Provider, intent: Pending["intent"] = "sign-in"): string | null {
    const verifier = createVerifier();
    const pending: Pending = {
      intent,
      provider,
      startedAt: Date.now(),
      userId: intent === "delete" ? (this.state.user?.id ?? null) : null,
      verifier,
    };
    try {
      window.sessionStorage.setItem(PENDING_KEY, JSON.stringify(pending));
    } catch {
      return "This browser does not let the page keep anything, which signing in this way needs.";
    }
    if (this.state.problem) this.set({ ...this.state, problem: null });
    const redirectTo = withoutCallback(window.location.href).split("#")[0];
    window.location.assign(authorizeUrl({ base: SUPABASE_URL, challenge: challengeOf(verifier), provider, redirectTo }));
    return null;
  }

  /** Back from the provider: exchange the code (with this tab's verifier) for a session. */
  private async finishProvider(pending: Pending, callback: Exclude<Callback, { kind: "none" }>) {
    const confirming = pending.intent === "delete";
    let outcome: Confirmation["outcome"] = "failed";
    let appleToken: Confirmation["appleToken"] = null;
    if (callback.kind === "error") {
      outcome = callback.cancelled ? "cancelled" : "failed";
      if (!callback.cancelled) console.error("[sign-in]", pending.provider, callback.code, callback.description);
    } else {
      const answer = await exchangeCode(callback.code, pending.verifier);
      if (answer === "offline") outcome = "offline";
      else if (answer === null) outcome = "failed";
      else if (confirming && subjectOf(answer.access_token) !== pending.userId) {
        // Another account answered at the provider. Its session is not taken up.
        outcome = "other-account";
        void endSession(answer.access_token);
      } else {
        const { error } = await supabase().auth.setSession({ access_token: answer.access_token, refresh_token: answer.refresh_token });
        if (error) outcome = /fetch|network|load failed/i.test(error.message) ? "offline" : "failed";
        else {
          outcome = "confirmed";
          if (pending.provider === "apple" && (answer.provider_refresh_token || answer.provider_token)) {
            appleToken = { access_token: answer.provider_token || undefined, refresh_token: answer.provider_refresh_token || undefined };
          }
        }
      }
    }
    if (confirming) this.confirmation = { appleToken, outcome, provider: pending.provider };
    const problem: SignInProblem | null =
      !confirming && (outcome === "failed" || outcome === "offline") ? { kind: outcome, provider: pending.provider } : null;
    this.set({ ...this.state, problem, ready: true });
  }

  /** The sign-in page has shown the problem, or another attempt begins. */
  clearProblem() {
    if (this.state.problem) this.set({ ...this.state, problem: null });
  }

  /**
   * The ways this account signs in, as the Auth server lists them; null when
   * it cannot be asked (offline) and the stored session does not say.
   */
  async identities(): Promise<Identity[] | null> {
    const read = (user: { identities?: { identity_data?: Record<string, unknown>; provider: string }[] } | null | undefined) =>
      user?.identities ? user.identities.map((identity) => ({ email: String(identity.identity_data?.email ?? ""), provider: identity.provider })) : null;
    try {
      const { data } = await supabase().auth.getUser();
      const listed = read(data.user);
      if (listed) return listed;
    } catch {
      // Offline: what the stored session knows, below.
    }
    const { data } = await supabase().auth.getSession();
    return read(data.session?.user);
  }

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  getState = () => this.state;

  private set(next: AuthState) {
    this.state = next;
    this.notify();
  }

  private notify() {
    for (const listener of this.listeners) listener();
  }

  /** Email a 6-digit code. Creates the account on first use. */
  async sendCode(email: string): Promise<string | null> {
    const { error } = await supabase().auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
    return error ? error.message : null;
  }

  /** Sign in with the code from the email. */
  async verifyCode(email: string, code: string): Promise<string | null> {
    const { error } = await supabase().auth.verifyOtp({ email, token: code, type: "email" });
    if (!error) return null;
    // App Review's demo account (spec §17.1): Auth refused the code as wrong
    // or expired, so this deployment's server may know it. Whatever it says,
    // a refusal is shown as Auth's own.
    if (REVIEW_SIGNIN && /expired|invalid/i.test(error.message) && (await reviewSignIn(email, code))) return null;
    return error.message;
  }

  /**
   * Prove again who is signed in: email a code to the account's own address.
   * Typing it in (`verifyCode`) gives a session that was authenticated just
   * now, which account deletion asks for.
   */
  async sendReauthCode(): Promise<string | null> {
    const email = this.state.user?.email;
    if (!email) return "Not signed in";
    const { error } = await supabase().auth.signInWithOtp({ email, options: { shouldCreateUser: false } });
    return error ? error.message : null;
  }

  /** Ask to change the account's email: a code is sent to the new address. */
  async requestEmailChange(email: string): Promise<string | null> {
    const { error } = await supabase().auth.updateUser({ email });
    return error ? error.message : null;
  }

  /** Confirm the new address with the code sent to it. */
  async confirmEmailChange(email: string, code: string): Promise<string | null> {
    const { error } = await supabase().auth.verifyOtp({ email, token: code, type: "email_change" });
    return error ? error.message : null;
  }

  /** A valid access token for a request to this app's own server routes, or null. */
  async freshToken(): Promise<string | null> {
    const { data } = await supabase().auth.getSession();
    return data.session?.access_token ?? this.accessToken;
  }

  /** End the session on this device. The caller clears the device's copy. */
  async signOut() {
    this.signingOut = true;
    remember(null);
    try {
      await supabase().auth.signOut({ scope: "local" });
    } finally {
      this.signingOut = false;
      if (this.state.user) this.set({ ended: false, problem: null, ready: true, user: null });
    }
  }
}

type Exchanged = { access_token: string; provider_refresh_token?: string | null; provider_token?: string | null; refresh_token: string };

/**
 * `POST /auth/v1/token?grant_type=pkce`: the code from the address and the
 * verifier this tab kept. The Auth server checks that the verifier is the
 * one whose SHA-256 it was given at the start. Null when it refuses.
 */
async function exchangeCode(code: string, verifier: string): Promise<Exchanged | "offline" | null> {
  let response: Response;
  try {
    response = await fetch(`${SUPABASE_URL}/auth/v1/token?grant_type=pkce`, {
      body: JSON.stringify({ auth_code: code, code_verifier: verifier }),
      headers: { apikey: SUPABASE_ANON_KEY, "Content-Type": "application/json" },
      method: "POST",
    });
  } catch {
    return "offline";
  }
  try {
    const json = (await response.json()) as Partial<Exchanged>;
    if (response.ok && typeof json.access_token === "string" && typeof json.refresh_token === "string") return json as Exchanged;
    console.error("[sign-in] the code was refused", response.status);
  } catch {
    // Not JSON: refused.
  }
  return null;
}

/**
 * Whether this deployment's server has the App Review sign-in
 * (NEXT_PUBLIC_REVIEW_SIGNIN=1 beside REVIEW_EMAIL / REVIEW_CODE on the
 * server). Only a switch: the address and the code stay on the server.
 */
export const REVIEW_SIGNIN = process.env.NEXT_PUBLIC_REVIEW_SIGNIN === "1";

/**
 * `POST /api/auth/review-code`: the server answers a session for the review
 * account's address and code, and 401 for anything else. True when signed in.
 */
async function reviewSignIn(email: string, code: string): Promise<boolean> {
  try {
    const response = await fetch("/api/auth/review-code", {
      body: JSON.stringify({ code, email }),
      headers: { "Content-Type": "application/json" },
      method: "POST",
    });
    if (!response.ok) return false;
    const answer = (await response.json()) as Partial<Exchanged>;
    if (typeof answer.access_token !== "string" || typeof answer.refresh_token !== "string") return false;
    const { error } = await supabase().auth.setSession({ access_token: answer.access_token, refresh_token: answer.refresh_token });
    return !error;
  } catch {
    return false;
  }
}

/** Ends a session that was made but not taken up. Best effort. */
async function endSession(accessToken: string) {
  try {
    await fetch(`${SUPABASE_URL}/auth/v1/logout?scope=local`, {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${accessToken}` },
      method: "POST",
    });
  } catch {
    // It expires by itself.
  }
}
