// SPDX-License-Identifier: AGPL-3.0-or-later

import { Circle, Minus, Pencil, Square, Triangle } from "lucide-react";
import type { ShapeChoice } from "../../../_lib/board/tools";

/**
 * The right-triangle shape icon: a 24-unit outline triangle with the right
 * angle at the bottom-left, in the current colour, stroke 2.6, round joins.
 */
export function RightTriangleIcon({ size = 18 }: { size?: number }) {
  return (
    <svg
      aria-hidden="true"
      fill="none"
      height={size}
      stroke="currentColor"
      strokeLinejoin="round"
      strokeWidth={2.6}
      viewBox="0 0 24 24"
      width={size}
    >
      <path d="M5 4 L5 20 L20 20 Z" />
    </svg>
  );
}

export function ShapeIcon({ shape, size = 18 }: { shape: ShapeChoice; size?: number }) {
  const props = { "aria-hidden": true, size, strokeWidth: 2.6 } as const;
  switch (shape) {
    case "freehand":
      return <Pencil {...props} />;
    case "line":
      return <Minus {...props} />;
    case "square":
      return <Square {...props} />;
    case "circle":
      return <Circle {...props} />;
    case "triangle":
      return <Triangle {...props} />;
    case "rightTriangle":
      return <RightTriangleIcon size={size} />;
  }
}
