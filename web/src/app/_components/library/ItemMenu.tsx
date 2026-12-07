// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { Ellipsis } from "lucide-react";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { useStrings } from "../../_lib/i18n";

/**
 * The "⋯" menu on a library card. Renders a wrapper with the trigger button
 * and, while open, a panel of the given buttons (the library stylesheet
 * styles both through `.menu > div > button` and `.menu > div > div button`).
 * Closes on an outside pointerdown, Escape, or (with `closeOnSelect`) after
 * any item is clicked.
 */
export function ItemMenu({
  children,
  closeOnSelect = false,
}: {
  children: ReactNode;
  closeOnSelect?: boolean;
}) {
  const { t } = useStrings();
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement | null>(null);
  const triggerRef = useRef<HTMLButtonElement | null>(null);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent) => {
      if (!rootRef.current?.contains(event.target as Node)) setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      event.stopPropagation();
      setOpen(false);
      triggerRef.current?.focus();
    };
    window.addEventListener("pointerdown", onPointerDown, true);
    window.addEventListener("keydown", onKeyDown, true);
    return () => {
      window.removeEventListener("pointerdown", onPointerDown, true);
      window.removeEventListener("keydown", onKeyDown, true);
    };
  }, [open]);

  return (
    <div ref={rootRef} style={{ position: "relative" }}>
      <button
        aria-expanded={open}
        aria-haspopup="menu"
        aria-label={t.moreActions}
        onClick={() => setOpen((value) => !value)}
        ref={triggerRef}
        title={t.moreActions}
        type="button"
      >
        <Ellipsis aria-hidden="true" size={18} />
      </button>
      {open ? (
        <div
          onClick={(event) => {
            if (closeOnSelect && (event.target as Element).closest("button")) setOpen(false);
          }}
          role="menu"
          style={{
            background: "#ffffff",
            border: "1px solid rgba(23, 28, 56, 0.12)",
            borderRadius: 10,
            bottom: "calc(100% + 4px)",
            boxShadow: "0 12px 32px rgba(14, 16, 32, 0.18)",
            display: "flex",
            flexDirection: "column",
            gap: 2,
            minWidth: 160,
            padding: 6,
            position: "absolute",
            right: 0,
            zIndex: 20,
          }}
        >
          {children}
        </div>
      ) : null}
    </div>
  );
}
