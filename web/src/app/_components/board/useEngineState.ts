// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useSyncExternalStore } from "react";
import type { Camera } from "../../_lib/board/camera";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import type { Board } from "../../_lib/board/types";

/** The live board, re-rendering when it is replaced. */
export function useLiveBoard(engine: BoardEngine): Board {
  const read = () => engine.board;
  return useSyncExternalStore(engine.subscribeBoard, read, read);
}

/** The camera, re-rendering on every pan and zoom (keep users small). */
export function useCamera(engine: BoardEngine): Camera {
  return useSyncExternalStore(engine.subscribeCamera, engine.getCamera, engine.getCamera);
}
