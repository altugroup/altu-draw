// SPDX-License-Identifier: AGPL-3.0-or-later

import * as momentum from "../../../app/_lib/board/input/momentum";
import { area, type FnSpec, type In } from "../harness";

/** Pan momentum and the soft start of a finger pan (spec §2.2.1). */
function runPanMomentum(i: In) {
  const m = new momentum.PanMomentum();
  const steps = [];
  for (const op of i.ops as In[]) {
    let returned: unknown = null;
    switch (op.op) {
      case "track":
        m.track(op.t, op.position);
        break;
      case "clear":
        m.clear();
        break;
      case "release":
        returned = m.release(op.t);
        break;
      case "frame":
        returned = m.frame(op.t);
        break;
      case "stop":
        m.stop();
        break;
      default:
        throw new Error(`PanMomentum: unknown op ${op.op}`);
    }
    steps.push({ gliding: m.gliding, returned });
  }
  return { steps };
}

export const MOMENTUM_FNS: FnSpec[] = [
  ...area("input", "_lib/board/input/momentum.ts", {
    "momentum.constants": {
      input: {},
      kind: "constant",
      output:
        "{ DECAY_PER_MS, EASE_IN_GAIN, EASE_IN_PX, MAX_RELEASE_SPEED, MIN_RELEASE_SPEED, SAMPLE_WINDOW_MS, STILL_MS, STOP_SPEED }",
      run: () => ({ ...momentum.MOMENTUM }),
      symbol: "MOMENTUM",
    },
    "momentum.releaseVelocity": {
      input: { releaseAt: "number (ms)", samples: "{ t, x, y }[] (ms, screen px; oldest first)" },
      output: "Point (px per ms)",
      run: (i: In) => momentum.releaseVelocity(i.samples, i.releaseAt),
    },
    "momentum.glideStart": {
      input: { velocity: "Point (px per ms)" },
      output: "Point | null",
      run: (i: In) => momentum.glideStart(i.velocity),
    },
    "momentum.momentumStep": {
      input: { dtMs: "number", velocity: "Point (px per ms)" },
      notes: "Uses r ** dt and Math.log: tolerance 1e-12 relative.",
      output: "{ dx, dy, velocity: Point | null }",
      run: (i: In) => momentum.momentumStep(i.velocity, i.dtMs),
      tolerance: { abs: 1e-12, rel: 1e-12 },
    },
    "momentum.glideDistance": {
      input: { velocity: "Point (px per ms)" },
      output: "number (px)",
      run: (i: In) => momentum.glideDistance(i.velocity),
      tolerance: { abs: 1e-12, rel: 1e-12 },
    },
    "momentum.easeInPan": {
      input: { dx: "number (px)", dy: "number (px)" },
      output: "Point (px)",
      run: (i: In) => momentum.easeInPan(i.dx, i.dy),
    },
    "momentum.PanMomentum": {
      input: {
        ops: 'list of { op: "track", t, position: Point } | { op: "release" | "frame", t } | { op: "clear" | "stop" }',
      },
      kind: "sequence",
      notes:
        "One step per op. `returned` is release's boolean, frame's displacement (Point) or null, else null; `gliding` is read after the op.",
      output: "{ steps: { gliding: boolean, returned: boolean | Point | null }[] }",
      run: runPanMomentum,
      symbol: "PanMomentum",
      tolerance: { abs: 1e-12, rel: 1e-12 },
    },
  }),
];
