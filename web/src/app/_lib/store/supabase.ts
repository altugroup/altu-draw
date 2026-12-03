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
  head_seq: number;
  id: string;
  owner_id: string;
  patch_bytes: number;
  snapshot_seq: number;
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
    };
    Tables: {
      board_files: Table<BoardFileRow, "board_id" | "hash" | "ext" | "byte_size">;
      boards: Table<BoardInfoRow, never>;
      library_nodes: Table<LibraryNodeRow, "id" | "kind">;
      stickers: Table<StickerDbRow, "id" | "number" | "width" | "height" | "body">;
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
