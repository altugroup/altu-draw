// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useRef } from "react";
import { ImageCache } from "../_lib/board/render/scene";
import { paintThumbnail } from "../_lib/board/render/thumbnail";
import type { BoardContent } from "../_lib/board/types";

/**
 * A static picture of board content, fitted to the element's size (library
 * cards, sticker tiles). Repaints when the content, the size or an image
 * finishes loading.
 */
export function BoardThumbnail({
  className,
  content,
}: {
  className?: string;
  content: BoardContent;
}) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    let frame = 0;
    const paint = () => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        const rect = canvas.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          paintThumbnail(canvas, content, rect.width, rect.height, images);
        }
      });
    };
    const images = new ImageCache(paint);
    const observer = new ResizeObserver(paint);
    observer.observe(canvas);
    paint();
    return () => {
      cancelAnimationFrame(frame);
      observer.disconnect();
    };
  }, [content]);

  return (
    <canvas
      aria-hidden="true"
      className={className}
      ref={canvasRef}
      style={{ display: "block", height: "100%", width: "100%" }}
    />
  );
}
