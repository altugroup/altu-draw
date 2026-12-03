// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { ChevronDown } from "lucide-react";
import {
  SHAPE_KEYS,
  SHAPE_LABELS,
  SHAPE_ORDER,
  type ShapeChoice,
} from "../../../_lib/board/tools";
import { Dropdown } from "../../ui/Dropdown";
import { ShapeIcon } from "./icons";
import styles from "./toolbar.module.css";

/** The shape type dropdown (spec §14.2 item 6). */
export function ShapePicker({
  hints,
  onChange,
  value,
}: {
  hints: boolean;
  onChange: (shape: ShapeChoice) => void;
  value: ShapeChoice;
}) {
  return (
    <Dropdown
      ariaLabel="Shape"
      onChange={onChange}
      options={SHAPE_ORDER.map((shape) => ({
        hint: hints ? <kbd className={styles.keyCap}>{SHAPE_KEYS[shape]}</kbd> : undefined,
        icon: <ShapeIcon shape={shape} size={16} />,
        label: SHAPE_LABELS[shape],
        value: shape,
      }))}
      title={`Shape: ${SHAPE_LABELS[value]}`}
      trigger={(open) => (
        <>
          <ShapeIcon shape={value} />
          {hints ? (
            <kbd className={styles.keyCap}>{SHAPE_KEYS[value]}</kbd>
          ) : (
            <ChevronDown
              aria-hidden="true"
              className={styles.chevron}
              data-open={open || undefined}
              size={12}
              strokeWidth={3}
            />
          )}
        </>
      )}
      triggerClassName={styles.dropdownTrigger}
      value={value}
    />
  );
}
