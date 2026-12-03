// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Group } from "../samples.ts";
import { GEOMETRY_GROUPS } from "./geometry.ts";
import { RENDER_GROUPS } from "./render.ts";
import { RULE_GROUPS } from "./rules.ts";
import { SEQUENCE_GROUPS } from "./sequences.ts";
import { SESSION_GROUPS } from "./session.ts";

export const GROUPS: Group[] = [...GEOMETRY_GROUPS, ...RULE_GROUPS, ...SEQUENCE_GROUPS, ...RENDER_GROUPS, ...SESSION_GROUPS];
