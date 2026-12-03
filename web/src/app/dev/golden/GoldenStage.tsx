// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import boardStyles from "../../_components/board/board.module.css";
import { TextLayer } from "../../_components/board/text/TextLayer";
import type { Camera } from "../../_lib/board/camera";
import { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { mountBoard } from "../../_lib/board/engine/mount";
import { fileExt, setFileStore } from "../../_lib/board/files";
import type { Board } from "../../_lib/board/types";
import { GOLDEN_VIEWS, goldenShot, type GoldenView } from "./views";

/**
 * The board surface on its own (canvas layers and text layer, exactly as
 * `CanvasBoard` stacks them; no toolbar, overlay or notices), at a fixed
 * size, showing whatever board the golden-render script passes in.
 */

type Job = { board: Board; camera: Camera; done: (info: RenderInfo) => void; grid: boolean; height: number; id: number; width: number };
type RenderInfo = { camera: Camera; fonts: string[]; grid: boolean; images: number; texts: number };

type GoldenApi = {
  render(board: Board, view: GoldenView, width: number, height: number): Promise<RenderInfo>;
  views: readonly string[];
};

const frame = () => new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));

export function GoldenStage() {
  const [job, setJob] = useState<Job | null>(null);

  useEffect(() => {
    // Pictures come from fixtures/files/ by hash (./files/[name]/route.ts).
    setFileStore({
      put: () => Promise.reject(new Error("the golden page stores nothing")),
      url: (file) => Promise.resolve(`/dev/golden/files/${file.hash}.${fileExt(file.format)}`),
    });
    let next = 1;
    const api: GoldenApi = {
      render: (board, view, width, height) =>
        new Promise((done) => {
          const shot = goldenShot(board, view, width, height);
          setJob({ board, done, height, id: next++, width, ...shot });
        }),
      views: GOLDEN_VIEWS,
    };
    (window as unknown as { __golden?: GoldenApi }).__golden = api;
    return () => {
      delete (window as unknown as { __golden?: GoldenApi }).__golden;
      setFileStore(null);
    };
  }, []);

  return (
    <div style={{ background: "#000", inset: 0, position: "fixed" }}>
      {job ? <Stage job={job} key={job.id} /> : null}
    </div>
  );
}

function Stage({ job }: { job: Job }) {
  const [engine] = useState(() => {
    const created = new BoardEngine(job.board);
    created.ui.set({ grid: job.grid });
    return created;
  });
  const ui = useSyncExternalStore(engine.ui.subscribe, engine.ui.get, engine.ui.get);

  const surfaceRef = useRef<HTMLDivElement | null>(null);
  const boardRef = useRef<HTMLCanvasElement | null>(null);
  const liveRef = useRef<HTMLCanvasElement | null>(null);
  const frontRef = useRef<HTMLCanvasElement | null>(null);
  const previewRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const unmount = mountBoard(engine, {
      board: boardRef.current!,
      front: frontRef.current!,
      live: liveRef.current!,
      preview: previewRef.current!,
      surface: surfaceRef.current!,
    });
    engine.setCamera(job.camera);

    let cancelled = false;
    void (async () => {
      // Text boxes are laid out, then their fonts (the UI face, KaTeX) load.
      await frame();
      await frame();
      await document.fonts.ready;
      // Every picture decoded (the cache starts loading on first use).
      const sources = [...new Map(job.board.images.map((image) => [image.file.hash, image.file])).values()];
      const deadline = performance.now() + 15000;
      while (!cancelled && sources.some((file) => !engine.renderer.images.get(file)) && performance.now() < deadline) {
        await frame();
      }
      await document.fonts.ready;
      engine.renderer.invalidateAll();
      engine.renderer.flush();
      await frame();
      await frame();
      if (cancelled) return;
      job.done({
        camera: engine.camera,
        fonts: [...document.fonts].filter((face) => face.status === "loaded").map((face) => `${face.family} ${face.weight} ${face.style}`).sort(),
        grid: job.grid,
        images: sources.length,
        texts: job.board.texts.length,
      });
    })();

    return () => {
      cancelled = true;
      unmount();
      engine.dispose();
    };
  }, [engine, job]);

  return (
    <div data-golden-stage style={{ height: job.height, left: 0, overflow: "hidden", position: "absolute", top: 0, width: job.width }}>
      <div className={boardStyles.surface} data-tool={ui.tool} ref={surfaceRef}>
        <canvas className={boardStyles.layer} ref={boardRef} />
        <canvas aria-hidden="true" className={boardStyles.overlay} ref={liveRef} />
        <canvas aria-hidden="true" className={boardStyles.overlay} ref={frontRef} />
        <div aria-hidden="true" className={boardStyles.preview} ref={previewRef} />
        <TextLayer engine={engine} ui={ui} />
      </div>
    </div>
  );
}
