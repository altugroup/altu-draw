// SPDX-License-Identifier: AGPL-3.0-or-later

import { supabase } from "./supabase";

/**
 * Sign-in (docs/PLAN.md §5 "Accounts"): Supabase Auth with a one-time code
 * sent by email and typed into the app.
 *
 * The app needs an account: everything is stored per account. Once signed
 * in, the device remembers who (`altu-draw.user` in localStorage), so the
 * app opens — on this device's copy — after a reload with no network, when
 * supabase-js cannot refresh its token and reports no session yet. Only a
 * real sign-out ends that: the user's own, or the server ending the session.
 */

export type SessionUser = { email: string; id: string };

export type AuthState = {
  /** The server ended the session (it expired or was revoked). */
  ended: boolean;
  /** Whether the first look at stored sessions has happened. */
  ready: boolean;
  user: SessionUser | null;
};

const USER_KEY = "altu-draw.user";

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

export class Auth {
  state: AuthState = { ended: false, ready: false, user: null };
  /** The current access token, for requests made without supabase-js. */
  accessToken: string | null = null;
  private signingOut = false;
  private readonly listeners = new Set<() => void>();

  start() {
    this.set({ ended: false, ready: true, user: remembered() });
    supabase().auth.onAuthStateChange((event, session) => {
      this.accessToken = session?.access_token ?? null;
      if (session?.user) {
        const user = { email: session.user.email ?? "", id: session.user.id };
        remember(user);
        if (this.state.user?.id !== user.id || this.state.user.email !== user.email || this.state.ended) {
          this.set({ ended: false, ready: true, user });
        } else {
          this.notify();
        }
      } else if (event === "SIGNED_OUT") {
        // Not ours: the session expired or was revoked. The account's data
        // stays on the device for when the same person signs in again.
        const ended = !this.signingOut && this.state.user !== null;
        remember(null);
        this.set({ ended, ready: true, user: null });
      }
      // INITIAL_SESSION without a session (offline, token not refreshed yet):
      // the remembered user stands.
    });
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
    return error ? error.message : null;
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
      if (this.state.user) this.set({ ended: false, ready: true, user: null });
    }
  }
}
