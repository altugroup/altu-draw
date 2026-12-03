// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useEffect, useId, type ReactNode } from "react";
import { createPortal } from "react-dom";
import styles from "./floating.module.css";
import { placementStyle, useFloatingPanel } from "./useFloatingPanel";

export type DropdownOption<T extends string> = {
  /** Right-aligned extra (a shortcut key cap). */
  hint?: ReactNode;
  icon?: ReactNode;
  label: string;
  value: T;
};

type DropdownProps<T extends string> = {
  ariaLabel: string;
  onChange: (value: T) => void;
  options: DropdownOption<T>[];
  title?: string;
  /** Trigger content; receives whether the menu is open. */
  trigger: (open: boolean) => ReactNode;
  triggerClassName?: string;
  value: T;
};

/**
 * A listbox dropdown (spec §14.8): the options are labelled by the trigger,
 * the current one is marked selected, and choosing one closes the menu and
 * returns focus to the trigger. Arrow keys move between options.
 */
export function Dropdown<T extends string>({
  ariaLabel,
  onChange,
  options,
  title,
  trigger,
  triggerClassName,
  value,
}: DropdownProps<T>) {
  const { close, open, panelRef, placement, toggle, triggerRef } = useFloatingPanel();
  const triggerId = useId();
  const listId = useId();

  // Focus the current option when the menu opens.
  useEffect(() => {
    if (!open) return;
    const current = panelRef.current?.querySelector<HTMLElement>('[aria-selected="true"]');
    current?.focus({ preventScroll: true });
  }, [open, panelRef]);

  const onListKeyDown = (event: React.KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
    event.preventDefault();
    const items = [...(panelRef.current?.querySelectorAll<HTMLElement>('[role="option"]') ?? [])];
    const index = items.indexOf(document.activeElement as HTMLElement);
    const next = items[(index + (event.key === "ArrowDown" ? 1 : items.length - 1)) % items.length];
    next?.focus();
  };

  return (
    <>
      <button
        aria-controls={open ? listId : undefined}
        aria-expanded={open}
        aria-haspopup="listbox"
        aria-label={ariaLabel}
        className={triggerClassName ?? styles.trigger}
        id={triggerId}
        onClick={toggle}
        ref={triggerRef}
        title={title}
        type="button"
      >
        {trigger(open)}
      </button>
      {open
        ? createPortal(
            <div
              aria-labelledby={triggerId}
              className={styles.panel}
              data-palm-guard=""
              id={listId}
              onKeyDown={onListKeyDown}
              ref={panelRef}
              role="listbox"
              style={placementStyle(placement)}
            >
              {options.map((option) => (
                <button
                  aria-selected={option.value === value}
                  className={styles.option}
                  key={option.value}
                  onClick={() => {
                    onChange(option.value);
                    close(true);
                  }}
                  role="option"
                  type="button"
                >
                  {option.icon}
                  <span className={styles.optionLabel}>{option.label}</span>
                  {option.hint}
                </button>
              ))}
            </div>,
            document.body
          )
        : null}
    </>
  );
}
