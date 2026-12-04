// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { gripClearLine, gripTop } from "./grip";

// Twin: ios/CanvasEngine/Tests/CanvasEngineTests/GripTests.swift
describe("grip placement (spec §9.6, §10.5; issue #9)", () => {
  it("sits 28 px above the box", () => {
    expect(gripTop(300)).toBe(272);
    expect(gripTop(26)).toBe(-2);
  });

  it("moves inside the box near the top of the view", () => {
    expect(gripTop(25)).toBe(29);
    expect(gripTop(0)).toBe(4);
    expect(gripTop(-500)).toBe(4);
  });

  it("stays below the clear line", () => {
    expect(gripTop(-232, 24)).toBe(28);
    expect(gripTop(40, 24)).toBe(44);
    expect(gripTop(50, 24)).toBe(22);
    expect(gripTop(-232, 70)).toBe(74);
  });

  it("takes the toolbar's bottom as the line only under the toolbar", () => {
    const toolbar = { maxX: 1068, maxY: 68, minX: 142, minY: 24 };
    expect(gripClearLine(121, 24, toolbar)).toBe(68);
    expect(gripClearLine(600, 24, toolbar)).toBe(68);
    expect(gripClearLine(106, 24, toolbar)).toBe(24);
    expect(gripClearLine(1068, 24, toolbar)).toBe(24);
    expect(gripClearLine(600, 0, null)).toBe(0);
    expect(gripClearLine(600, 24, { maxX: 0, maxY: 0, minX: 0, minY: 0 })).toBe(24);
  });
});
