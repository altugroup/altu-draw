// SPDX-License-Identifier: AGPL-3.0-or-later

/** The app icon's squiggle, as drawn in web/src/app/icon.svg. */
export const SQUIGGLE_PATH =
  "M224 692 C 328 456, 464 320, 586 372 C 698 420, 558 638, 640 650 C 704 659, 760 560, 800 516";

/**
 * The Altu Draw mark: the app icon's yellow squiggle on a navy rounded
 * square, inline (no network request). The twin of BrandMark in
 * ios/Canvas/Library/LibraryParts.swift.
 */
export function BrandMark({ className, size = 28 }: { className?: string; size?: number }) {
  return (
    <svg aria-hidden="true" className={className} height={size} viewBox="0 0 1024 1024" width={size}>
      <rect fill="var(--t-color-brand-navy)" height="1024" rx="224" width="1024" />
      <path
        d={SQUIGGLE_PATH}
        fill="none"
        stroke="var(--t-color-brand-yellow)"
        strokeLinecap="round"
        strokeLinejoin="round"
        strokeWidth="96"
      />
    </svg>
  );
}
