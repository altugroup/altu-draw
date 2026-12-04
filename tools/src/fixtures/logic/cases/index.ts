// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";
import { COLOUR_GROUPS } from "./colours.ts";
import { GEOMETRY_GROUPS } from "./geometry.ts";
import { LIBRARY_SELECTION_GROUPS } from "./librarySelection.ts";
import { LIVE_GROUPS } from "./live.ts";
import { MOMENTUM_GROUPS } from "./momentum.ts";
import { PRESENCE_GROUPS } from "./presence.ts";
import { RENDER_GROUPS } from "./render.ts";
import { RULE_GROUPS } from "./rules.ts";
import { SEQUENCE_GROUPS } from "./sequences.ts";
import { SESSION_GROUPS } from "./session.ts";
import { SHARE_GROUPS } from "./share.ts";
import { SIGN_IN_GROUPS } from "./signIn.ts";
import { TEACHING_GROUPS } from "./teaching.ts";

export const GROUPS: Group[] = [...GEOMETRY_GROUPS, ...RULE_GROUPS, ...SEQUENCE_GROUPS, ...MOMENTUM_GROUPS, ...RENDER_GROUPS, ...SESSION_GROUPS, ...LIBRARY_SELECTION_GROUPS, ...COLOUR_GROUPS, ...SIGN_IN_GROUPS, ...SHARE_GROUPS, ...PRESENCE_GROUPS, ...LIVE_GROUPS, ...TEACHING_GROUPS];
