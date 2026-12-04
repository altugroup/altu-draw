// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useId, type ReactNode } from "react";
import { createPortal } from "react-dom";
import styles from "./floating.module.css";
import { placementStyle, useFloatingPanel } from "./useFloatingPanel";

type PopoverProps = {
  /** Accessible name of the trigger; the panel dialog is named after it. */
  ariaLabel: string;
  /** Panel content; a function receives `close`. */
  children: ReactNode | ((close: () => void) => ReactNode);
  /** A selector: a press inside a match does not close the panel (it is not "outside"). */
  keepOpenWithin?: string;
  /** Extra class for the panel (its own width, padding…). */
  panelClassName?: string;
  /** Tooltip on the trigger. */
  title?: string;
  trigger: ReactNode;
  triggerClassName?: string;
};

/**
 * A toolbar popover (spec §14.8): a trigger button and a panel portalled to
 * `document.body`, announced as a dialog named after the trigger. The panel
 * is a palm-guarded zone (spec §4.5).
 */
export function Popover({
  ariaLabel,
  children,
  keepOpenWithin,
  panelClassName,
  title,
  trigger,
  triggerClassName,
}: PopoverProps) {
  const { close, open, panelRef, placement, toggle, triggerRef } = useFloatingPanel({ keepOpenWithin });
  const panelId = useId();

  return (
    <>
      <button
        aria-controls={open ? panelId : undefined}
        aria-expanded={open}
        aria-haspopup="dialog"
        aria-label={ariaLabel}
        className={triggerClassName ?? styles.trigger}
        onClick={toggle}
        ref={triggerRef}
        title={title}
        type="button"
      >
        {trigger}
      </button>
      {open
        ? createPortal(
            <div
              aria-label={ariaLabel}
              className={`${styles.panel} ${panelClassName ?? ""}`}
              data-palm-guard=""
              id={panelId}
              ref={panelRef}
              role="dialog"
              style={placementStyle(placement)}
            >
              {typeof children === "function" ? children(() => close()) : children}
            </div>,
            document.body
          )
        : null}
    </>
  );
}
