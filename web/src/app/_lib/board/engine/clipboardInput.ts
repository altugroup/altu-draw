// SPDX-License-Identifier: AGPL-3.0-or-later

import { readBoardClipboard } from "../../stickers";
import { isTypingTarget } from "../input/keyboard";
import { localPoint } from "../input/pointers";
import { fileKind } from "../imports/files";
import type { BoardEngine } from "./BoardEngine";
import { copySelection, deleteSelection, placeContent } from "./contentOps";
import { importFiles } from "./importer";

/**
 * Copy, cut and paste of board content, and pasting or dropping files
 * (spec §9.8, §10.1).
 *
 * Copy and cut run from the key press itself, because Safari fires no
 * `copy` event when nothing on the page is selected. The marker for the
 * system clipboard is written both through the async Clipboard API and, when
 * the browser does fire `copy`/`cut`, through the event's clipboard data.
 */

const FRESH_MS = 1500;

function pageTextSelected(): boolean {
  const selection = typeof window === "undefined" ? null : window.getSelection();
  return !!selection && !selection.isCollapsed && selection.toString().length > 0;
}

function filesOf(data: DataTransfer | null): File[] {
  if (!data) return [];
  const files = [...data.files];
  if (files.length > 0) return files;
  // Some browsers only expose pasted files through items.
  const fromItems: File[] = [];
  for (const item of data.items) {
    if (item.kind !== "file") continue;
    const file = item.getAsFile();
    if (file) fromItems.push(file);
  }
  return fromItems;
}

export function attachClipboard(engine: BoardEngine, surface: HTMLElement): () => void {
  let pending: { at: number; text: string } | null = null;

  const canCopy = (target: EventTarget | null) =>
    engine.state.tool === "select" &&
    engine.state.selection.length > 0 &&
    !isTypingTarget(target) &&
    !pageTextSelected();

  const copyNow = (cut: boolean) => {
    const text = copySelection(engine);
    if (!text) return;
    pending = { at: performance.now(), text };
    navigator.clipboard?.writeText(text).catch(() => {});
    if (cut && !engine.readOnly) deleteSelection(engine);
  };

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.defaultPrevented || !(event.metaKey || event.ctrlKey) || event.altKey) return;
    const key = event.key.toLowerCase();
    if ((key === "c" || key === "x") && canCopy(event.target)) copyNow(key === "x");
  };

  const onCopyEvent = (event: ClipboardEvent) => {
    if (!pending || performance.now() - pending.at > FRESH_MS || !event.clipboardData) return;
    event.clipboardData.setData("text/plain", pending.text);
    event.preventDefault();
    pending = null;
  };

  const onPaste = (event: ClipboardEvent) => {
    // Nothing is pasted onto a read-only board (spec §17.8).
    if (engine.readOnly) return;
    const data = event.clipboardData;
    const typing = isTypingTarget(event.target) || isTypingTarget(document.activeElement);
    const files = filesOf(data);
    const supported = files.filter((file) => fileKind(file) !== "other");
    // Images and PDFs are imported even while a text field has focus.
    if (supported.length > 0 || (files.length > 0 && !typing)) {
      event.preventDefault();
      void importFiles(engine, typing ? supported : files, { type: "paste" });
      return;
    }
    if (typing || !data) return;
    const copied = readBoardClipboard(data.getData("text/plain"));
    if (!copied) return;
    event.preventDefault();
    placeContent(engine, copied, engine.placementPoint());
  };

  const hasFiles = (event: DragEvent) => !!event.dataTransfer && [...event.dataTransfer.types].includes("Files");

  const onDragOver = (event: DragEvent) => {
    if (!hasFiles(event)) return;
    event.preventDefault();
    if (event.dataTransfer) event.dataTransfer.dropEffect = "copy";
  };

  const onDrop = (event: DragEvent) => {
    const files = filesOf(event.dataTransfer);
    if (files.length === 0) return;
    event.preventDefault();
    if (engine.readOnly) return;
    void importFiles(engine, files, { at: localPoint(surface, event), type: "drop" });
  };

  // A file dropped beside the board (on the toolbar…) must not make the
  // browser navigate away to it.
  const onWindowDrag = (event: DragEvent) => {
    if (hasFiles(event)) event.preventDefault();
  };

  window.addEventListener("keydown", onKeyDown);
  window.addEventListener("dragover", onWindowDrag);
  window.addEventListener("drop", onWindowDrag);
  document.addEventListener("copy", onCopyEvent);
  document.addEventListener("cut", onCopyEvent);
  document.addEventListener("paste", onPaste);
  surface.addEventListener("dragover", onDragOver);
  surface.addEventListener("drop", onDrop);
  return () => {
    window.removeEventListener("keydown", onKeyDown);
    window.removeEventListener("dragover", onWindowDrag);
    window.removeEventListener("drop", onWindowDrag);
    document.removeEventListener("copy", onCopyEvent);
    document.removeEventListener("cut", onCopyEvent);
    document.removeEventListener("paste", onPaste);
    surface.removeEventListener("dragover", onDragOver);
    surface.removeEventListener("drop", onDrop);
  };
}
