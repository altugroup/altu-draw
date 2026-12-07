// SPDX-License-Identifier: AGPL-3.0-or-later

import { classify, RemoteError, type Failure } from "./remote";
import type {
  AbuseReportInsert,
  AppConfigDbRow,
  BlockedUserRow,
  BoardAccessJson,
  LinkAccessJson,
  NodePersonRow,
  ProfileDbRow,
  ShareRole,
  SharedWithMeRow,
  Supabase,
} from "./supabase";

/**
 * The sharing calls of spec/collaboration.md §2.6 and §2.8, and the rows
 * they need (`app_config`, the caller's `profiles` row). A separate
 * interface from `Remote` so the sharing store can be tested with a fake.
 */

/** A refused sharing call: `code` (PT403, PT409, …), `message` (`board_full`, …) and the server's `details`. */
export class ShareError extends RemoteError {
  constructor(
    failure: RemoteError["failure"],
    message: string,
    code: string | undefined,
    readonly details: string | undefined
  ) {
    super(failure, message, code);
    this.name = "ShareError";
  }
}

export type Profile = { colour: number; displayName: string };
export type CommentAuthorRow = { colour: number | null; display_name: string | null; token: string; user_id: string };
export type ShareConfig = Pick<AppConfigDbRow, "realtime_tuning" | "share_max_live_editors" | "share_max_members" | "sharing_enabled">;

export interface ShareRemote {
  appConfig(): Promise<ShareConfig>;
  /** This account's comment author token on the board (collaboration §7.6.2); needs can_edit_board. */
  authorToken(boardId: string): Promise<string>;
  /** Every author token of the board with its account and profile (callers who can read the board). */
  commentAuthors(boardId: string): Promise<CommentAuthorRow[]>;
  boardAccess(boardId: string): Promise<BoardAccessJson>;
  cancelInvite(inviteId: string): Promise<void>;
  getProfile(): Promise<Profile | null>;
  getSharing(node: string): Promise<LinkAccessJson>;
  inviteToNode(node: string, email: string, role: ShareRole): Promise<{ inviteId: string }>;
  leaveNode(node: string): Promise<void>;
  markNodeOpened(node: string): Promise<void>;
  nodePeople(node: string): Promise<NodePersonRow[]>;
  /** The owner's pending invites on the node (id and address), for Cancel invite. */
  pendingInvites(node: string): Promise<{ email: string; id: string }[]>;
  openNodeLink(node: string, key: string): Promise<{ kind: "folder" | "canvas"; nodeId: string; role: string }>;
  ownedShareCounts(): Promise<{ node_id: string; people: number }[]>;
  redeemInvites(): Promise<number>;
  removeMember(node: string, user: string): Promise<void>;
  resetLink(node: string): Promise<LinkAccessJson>;
  saveProfile(profile: Profile): Promise<void>;
  setLinkAccess(node: string, mode: "restricted" | "link", role: ShareRole): Promise<LinkAccessJson>;
  setMemberRole(node: string, user: string, role: ShareRole): Promise<void>;
  sharedWithMe(): Promise<SharedWithMeRow[]>;
  shareSuggestions(prefix: string): Promise<{ display_name: string | null; email: string }[]>;
  /** Report a board, comment or person (collaboration §13.1); insert only. */
  reportAbuse(report: AbuseReportInsert): Promise<void>;
  /** Block someone (§13.2): leaves their nodes, removes them from this account's. */
  blockUser(user: string): Promise<void>;
  unblockUser(user: string): Promise<void>;
  blockedUsers(): Promise<BlockedUserRow[]>;
}

export class SupabaseShareRemote implements ShareRemote {
  constructor(
    private readonly client: Supabase,
    private readonly userId: () => string | null
  ) {}

  private async run<T>(request: PromiseLike<{ data: T; error: Failure | null; status?: number }>): Promise<T> {
    let result: { data: T; error: Failure | null; status?: number };
    try {
      result = await request;
    } catch (error) {
      throw new ShareError("offline", (error as Error).message, undefined, undefined);
    }
    if (result.error) {
      const failure = classify(result.error, result.status);
      // PT429 (invite_rate_limited) answers HTTP 429, which is "try later"
      // for saves; for these calls every PT/P0/22 code is a refusal.
      const refused = /^(PT|P0|22)/.test(result.error.code ?? "");
      throw new ShareError(refused ? "rejected" : failure.failure, failure.message, failure.code, result.error.details);
    }
    return result.data;
  }

  async appConfig() {
    const rows = await this.run(
      this.client.from("app_config").select("sharing_enabled,share_max_members,share_max_live_editors,realtime_tuning").limit(1)
    );
    const row = (rows ?? [])[0] as ShareConfig | undefined;
    return row ?? { realtime_tuning: {}, share_max_live_editors: 10, share_max_members: 30, sharing_enabled: false };
  }

  async getProfile() {
    const rows = await this.run(this.client.from("profiles").select("display_name,colour").limit(1));
    const row = (rows ?? [])[0] as Pick<ProfileDbRow, "colour" | "display_name"> | undefined;
    return row ? { colour: row.colour, displayName: row.display_name } : null;
  }

  async saveProfile(profile: Profile) {
    const user = this.userId();
    if (!user) throw new ShareError("auth", "not signed in", "28000", undefined);
    await this.run(
      this.client
        .from("profiles")
        .upsert({ colour: profile.colour, display_name: profile.displayName, user_id: user }, { onConflict: "user_id" })
    );
  }

  async boardAccess(boardId: string) {
    return (await this.run(this.client.rpc("board_access", { p_board_id: boardId }))) as BoardAccessJson;
  }

  async inviteToNode(node: string, email: string, role: ShareRole) {
    return (await this.run(this.client.rpc("invite_to_node", { p_email: email, p_node: node, p_role: role }))) as { inviteId: string };
  }

  async cancelInvite(inviteId: string) {
    await this.run(this.client.rpc("cancel_invite", { p_invite: inviteId }));
  }

  async redeemInvites() {
    return Number(await this.run(this.client.rpc("redeem_invites"))) || 0;
  }

  async setLinkAccess(node: string, mode: "restricted" | "link", role: ShareRole) {
    return (await this.run(this.client.rpc("set_link_access", { p_mode: mode, p_node: node, p_role: role }))) as LinkAccessJson;
  }

  async resetLink(node: string) {
    return (await this.run(this.client.rpc("reset_link", { p_node: node }))) as LinkAccessJson;
  }

  async getSharing(node: string) {
    return (await this.run(this.client.rpc("get_sharing", { p_node: node }))) as LinkAccessJson;
  }

  async pendingInvites(node: string) {
    const rows = await this.run(
      this.client
        .from("node_invites")
        .select("id,email_normalised")
        .eq("node_id", node)
        .is("accepted_at", null)
        .is("cancelled_at", null)
        .gt("expires_at", new Date().toISOString())
    );
    return (rows ?? []).map((row) => ({ email: row.email_normalised, id: row.id }));
  }

  async openNodeLink(node: string, key: string) {
    return (await this.run(this.client.rpc("open_node_link", { p_key: key, p_node: node }))) as { kind: "folder" | "canvas"; nodeId: string; role: string };
  }

  async leaveNode(node: string) {
    await this.run(this.client.rpc("leave_node", { p_node: node }));
  }

  async setMemberRole(node: string, user: string, role: ShareRole) {
    await this.run(this.client.rpc("set_member_role", { p_node: node, p_role: role, p_user: user }));
  }

  async removeMember(node: string, user: string) {
    await this.run(this.client.rpc("remove_member", { p_node: node, p_user: user }));
  }

  async markNodeOpened(node: string) {
    await this.run(this.client.rpc("mark_node_opened", { p_node: node }));
  }

  async authorToken(boardId: string) {
    return String(await this.run(this.client.rpc("get_or_create_author_token", { p_board_id: boardId })));
  }

  async commentAuthors(boardId: string) {
    return (await this.run(this.client.rpc("comment_authors", { p_board_id: boardId }))) ?? [];
  }

  async nodePeople(node: string) {
    return (await this.run(this.client.rpc("node_people", { p_node: node }))) ?? [];
  }

  async shareSuggestions(prefix: string) {
    return (await this.run(this.client.rpc("share_suggestions", { p_prefix: prefix }))) ?? [];
  }

  async sharedWithMe() {
    return (await this.run(this.client.rpc("shared_with_me"))) ?? [];
  }

  async ownedShareCounts() {
    return (await this.run(this.client.rpc("owned_share_counts"))) ?? [];
  }

  async reportAbuse(report: AbuseReportInsert) {
    // No select grant: the row is not returned.
    await this.run(this.client.from("abuse_reports").insert(report));
  }

  async blockUser(user: string) {
    await this.run(this.client.rpc("block_user", { p_user: user }));
  }

  async unblockUser(user: string) {
    await this.run(this.client.rpc("unblock_user", { p_user: user }));
  }

  async blockedUsers() {
    return (await this.run(this.client.rpc("blocked_users"))) ?? [];
  }
}

/** The error's server message when it is a sharing refusal with that code, else null. */
export function shareFailure(error: unknown): { code: string; details?: string; message: string } | null {
  if (!(error instanceof RemoteError) || error.failure !== "rejected" || !error.code) return null;
  return { code: error.code, details: error instanceof ShareError ? error.details : undefined, message: error.message };
}

/** A backend without sharing (unit tests, and until the app's own is set up): the switch is off. */
export const noShareRemote: ShareRemote = new Proxy({} as ShareRemote, {
  get: (_target, name) =>
    name === "then"
      ? undefined
      : name === "appConfig"
      ? async () => ({ realtime_tuning: {}, share_max_live_editors: 10, share_max_members: 30, sharing_enabled: false })
      : name === "getProfile"
        ? async () => null
        : async () => {
            throw new ShareError("rejected", "sharing_disabled", "PT403", undefined);
          },
});
