// SPDX-License-Identifier: AGPL-3.0-or-later

import { COLOUR_FNS } from "./fns/colours";
import { GEOMETRY_FNS } from "./fns/geometry";
import { LIBRARY_SELECTION_FNS } from "./fns/librarySelection";
import { LIVE_FNS } from "./fns/live";
import { MOMENTUM_FNS } from "./fns/momentum";
import { PRESENCE_FNS } from "./fns/presence";
import { RENDER_FNS } from "./fns/render";
import { RULE_FNS } from "./fns/rules";
import { SEQUENCE_FNS } from "./fns/sequences";
import { SESSION_FNS } from "./fns/session";
import { SHARE_FNS } from "./fns/share";
import { SIGN_IN_FNS } from "./fns/signIn";
import { TEACHING_FNS } from "./fns/teaching";
import { fromJson, toJson, type FnSpec } from "./harness";

/**
 * Every engine function the logic vectors cover, by `fn` id. The Vitest
 * runner and the vector generator both go through `runFn`, so a vector file
 * is by construction something this registry can replay.
 */
export const LOGIC_FNS: FnSpec[] = [
  ...GEOMETRY_FNS,
  ...RULE_FNS,
  ...SEQUENCE_FNS,
  ...MOMENTUM_FNS,
  ...RENDER_FNS,
  ...SESSION_FNS,
  ...LIBRARY_SELECTION_FNS,
  ...COLOUR_FNS,
  ...SIGN_IN_FNS,
  ...SHARE_FNS,
  ...PRESENCE_FNS,
  ...LIVE_FNS,
  ...TEACHING_FNS,
];

export const LOGIC_FN_BY_ID = new Map<string, FnSpec>();
for (const spec of LOGIC_FNS) {
  if (LOGIC_FN_BY_ID.has(spec.id)) throw new Error(`duplicate logic fn id ${spec.id}`);
  LOGIC_FN_BY_ID.set(spec.id, spec);
}

/** Run one function on an input in JSON form; the result is in JSON form. */
export function runFn(id: string, input: unknown): unknown {
  const spec = LOGIC_FN_BY_ID.get(id);
  if (!spec) throw new Error(`unknown logic fn ${id}`);
  // Through JSON text and back: the function sees exactly what a vector file holds.
  const decoded = fromJson(JSON.parse(JSON.stringify(input)));
  return JSON.parse(JSON.stringify(toJson((spec.run as (input: unknown) => unknown)(decoded))));
}
