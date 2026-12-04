// SPDX-License-Identifier: AGPL-3.0-or-later

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

/**
 * The one Supabase client of the web app (docs/PLAN.md §5), typed with the
 * schema of supabase/migrations. Everything that talks to the backend goes
 * through `remote.ts`, which is built on this.
 *
 * Configured by NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_ANON_KEY
 * (web/.env.example). Without them the app talks to the local stack
 * (`pnpm db:start`), whose anon key is the Supabase CLI's fixed demo key.
 */

const LOCAL_URL = "http://127.0.0.1:44321";
const LOCAL_ANON_KEY =
  "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9.CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0";

export const SUPABASE_URL = (process.env.NEXT_PUBLIC_SUPABASE_URL || LOCAL_URL).replace(/\/+$/, "");
export const SUPABASE_ANON_KEY = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || LOCAL_ANON_KEY;

/** Where supabase-js keeps the session in localStorage. */
export const AUTH_STORAGE_KEY = "altu-draw-auth";

export const FILES_BUCKET = "files";

type Timestamps = { created_at: string; updated_at: string };

export type LibraryNodeRow = Timestamps & {
  /** The node's folders from the top level down to its parent (set by the server only). */
  ancestors: string[];
  deleted: boolean;
  deleted_at: string | null;
  id: string;
  kind: "folder" | "canvas";
  name: string;
  owner_id: string;
  parent_id: string | null;
  sort_order: number;
};

export type BoardInfoRow = Timestamps & {
  /** The live channel's epoch (spec/collaboration.md §4.1). */
  channel_epoch: number;
  head_seq: number;
  id: string;
  owner_id: string;
  patch_bytes: number;
  snapshot_seq: number;
};

/** The caller's own `profiles` row (spec/collaboration.md §2.1); others' only through functions. */
export type ProfileDbRow = Timestamps & {
  colour: number;
  display_name: string;
  user_id: string;
};

/** `app_config`, the one row of service settings (readable by every signed-in account). */
export type AppConfigDbRow = {
  realtime_tuning: Record<string, unknown>;
  share_max_live_editors: number | null;
  share_max_members: number | null;
  sharing_enabled: boolean;
};

export type ShareRole = "editor" | "viewer";

export type NodeInviteDbRow = {
  accepted_at: string | null;
  cancelled_at: string | null;
  created_at: string;
  email_normalised: string;
  expires_at: string;
  id: string;
  invited_by: string;
  node_id: string;
  role: ShareRole;
};
/** `{ mode, role, key }` from set_link_access, reset_link and get_sharing. */
export type LinkAccessJson = { key: string; mode: "restricted" | "link"; role: ShareRole };

/** `board_access` (spec/collaboration.md §2.6); for `gone` every other key is null. */
export type BoardAccessJson = {
  epoch: number | null;
  liveEligible: boolean | null;
  owner: { colour: number | null; displayName: string | null; userId: string } | null;
  realtime_tuning: Record<string, unknown> | null;
  role: "owner" | ShareRole | null;
  shareRoot: string | null;
  state: "ok" | "read_only" | "paused" | "gone";
  title: string | null;
};

export type NodePersonRow = {
  colour: number | null;
  display_name: string | null;
  /** The owner only: members' and invitees' addresses. */
  email: string | null;
  joined_at: string | null;
  role: "owner" | ShareRole;
  source: "email" | "link" | null;
  status: "member" | "invited";
  /** Null for a pending invite. */
  user_id: string | null;
  /** The folder the access is inherited from; null for the node itself. */
  via: string | null;
  via_name: string | null;
};

export type SharedWithMeRow = {
  edited_at: string | null;
  kind: "folder" | "canvas";
  last_opened_at: string | null;
  node_id: string;
  opened_at: string | null;
  owner_colour: number | null;
  owner_id: string;
  owner_name: string | null;
  role: ShareRole;
  set_aside: boolean;
  shared_at: string;
  source: "email" | "link";
  state: "ok" | "paused";
  title: string;
};

export type BoardFileRow = {
  board_id: string;
  byte_size: number;
  created_at: string;
  ext: "jpg" | "png";
  hash: string;
  owner_id: string;
};

/** `body` is bytea: PostgREST carries it as a hex string, "\x0102…". */
export type StickerDbRow = Timestamps & {
  body: string;
  deleted: boolean;
  file_hashes: string[];
  height: number;
  id: string;
  number: number;
  owner_id: string;
  width: number;
};

/** One row per account (spec §9.3); `updated_at` is set by the server. */
export type UserPreferencesDbRow = {
  custom_colours: string[];
  quick_colours: string[];
  updated_at: string;
  user_id: string;
};

/** A report a client sends (spec/collaboration.md §13.1); everything else is the server's. */
export type ReportReason = "spam" | "harassment" | "sexual" | "violence" | "illegal" | "other";
export type AbuseReportInsert = {
  board_id: string;
  details: string | null;
  item_id: string | null;
  reason: ReportReason;
  reported_user_id: string | null;
};

/** `blocked_users()` (§13.3). */
export type BlockedUserRow = { blocked_at: string; colour: number | null; display_name: string | null; user_id: string };

type Table<Row, Required extends keyof Row> = {
  Insert: Pick<Row, Required> & Partial<Row>;
  Relationships: [];
  Row: Row;
  Update: Partial<Row>;
};

export type Database = {
  public: {
    CompositeTypes: Record<string, never>;
    Enums: Record<string, never>;
    Functions: {
      append_patch_b64: { Args: { p_board_id: string; p_body: string; p_patch_id: string }; Returns: number };
      board_changes_b64: {
        Args: { p_after_seq?: number; p_board_id: string };
        Returns: { body: string; kind: "snapshot" | "patch"; seq: number }[];
      };
      get_billing_state: { Args: Record<string, never>; Returns: unknown };
      legacy_import_begin: { Args: Record<string, never>; Returns: string | null };
      legacy_import_end: { Args: Record<string, never>; Returns: undefined };
      compact_board_b64: { Args: { p_board_id: string; p_seq: number; p_snapshot: string }; Returns: boolean };
      unused_board_files: {
        Args: { p_board_id: string; p_keep?: string[] };
        Returns: { ext: string; hash: string; path: string }[];
      };
      // ── Sharing (spec/collaboration.md §2.6, §2.8) ──
      board_access: { Args: { p_board_id: string }; Returns: BoardAccessJson };
      invite_to_node: {
        Args: { p_email: string; p_node: string; p_role: ShareRole };
        Returns: { inviteId: string; status: "invited" };
      };
      cancel_invite: { Args: { p_invite: string }; Returns: undefined };
      redeem_invites: { Args: Record<string, never>; Returns: number };
      set_link_access: {
        Args: { p_mode: "restricted" | "link"; p_node: string; p_role: ShareRole };
        Returns: LinkAccessJson;
      };
      reset_link: { Args: { p_node: string }; Returns: LinkAccessJson };
      get_sharing: { Args: { p_node: string }; Returns: LinkAccessJson };
      open_node_link: {
        Args: { p_key: string; p_node: string };
        Returns: { kind: "folder" | "canvas"; nodeId: string; role: "owner" | ShareRole };
      };
      leave_node: { Args: { p_node: string }; Returns: undefined };
      set_member_role: { Args: { p_node: string; p_role: ShareRole; p_user: string }; Returns: undefined };
      remove_member: { Args: { p_node: string; p_user: string }; Returns: undefined };
      mark_node_opened: { Args: { p_node: string }; Returns: undefined };
      node_people: { Args: { p_node: string }; Returns: NodePersonRow[] };
      share_suggestions: { Args: { p_prefix: string }; Returns: { display_name: string | null; email: string }[] };
      shared_with_me: { Args: Record<string, never>; Returns: SharedWithMeRow[] };
      owned_share_counts: { Args: Record<string, never>; Returns: { node_id: string; people: number }[] };
      get_or_create_author_token: { Args: { p_board_id: string }; Returns: string };
      comment_authors: { Args: { p_board_id: string }; Returns: { colour: number | null; display_name: string | null; token: string; user_id: string }[] };
      // ── Reporting and blocking (spec/collaboration.md §13) ──
      block_user: { Args: { p_user: string }; Returns: undefined };
      unblock_user: { Args: { p_user: string }; Returns: undefined };
      blocked_users: { Args: Record<string, never>; Returns: BlockedUserRow[] };
    };
    Tables: {
      app_config: Table<AppConfigDbRow & { id: boolean }, never>;
      board_files: Table<BoardFileRow, "board_id" | "hash" | "ext" | "byte_size">;
      boards: Table<BoardInfoRow, never>;
      library_nodes: Table<LibraryNodeRow, "id" | "kind">;
      profiles: Table<ProfileDbRow, "display_name" | "colour">;
      /** Readable by the node's owner only; written through the functions. */
      node_invites: Table<NodeInviteDbRow, never>;
      /** Insert only (no select): the columns a client may name (§13.1). */
      abuse_reports: Table<AbuseReportInsert, "board_id" | "reason">;
      stickers: Table<StickerDbRow, "id" | "number" | "width" | "height" | "body">;
      user_preferences: Table<UserPreferencesDbRow, "quick_colours">;
    };
    Views: Record<string, never>;
  };
};

export type Supabase = SupabaseClient<Database>;

let client: Supabase | null = null;

/** The client for this page. Browser only. */
export function supabase(): Supabase {
  client ??= createClient<Database>(SUPABASE_URL, SUPABASE_ANON_KEY, {
    auth: {
      autoRefreshToken: true,
      detectSessionInUrl: false,
      persistSession: true,
      storageKey: AUTH_STORAGE_KEY,
    },
  });
  return client;
}
