// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import { runReportAlert } from "./reportAlert";

describe("runReportAlert", () => {
  const now = new Date("2026-12-05T10:00:00Z");
  it("mails nothing when there is no new report", async () => {
    const send = vi.fn();
    const r = await runReportAlert({ listRecent: async () => [], countOpen: async () => 2, send, to: "a@b.c" }, now);
    expect(r).toEqual({ mailed: false, new: 0, open: 2 });
    expect(send).not.toHaveBeenCalled();
  });
  it("mails counts, reasons and ids only, looking back 65 minutes", async () => {
    const send = vi.fn(async () => {});
    const listRecent = vi.fn(async () => [{ id: "r1", reason: "spam", created_at: "2026-12-05T09:30:00Z" }]);
    const r = await runReportAlert({ listRecent, countOpen: async () => 3, send, to: "a@b.c" }, now);
    expect(listRecent).toHaveBeenCalledWith("2026-12-05T08:55:00.000Z");
    expect(r).toEqual({ mailed: true, new: 1, open: 3 });
    const mail = (send.mock.calls[0] as unknown as [{ subject: string; text: string; to: string }])[0];
    expect(mail.to).toBe("a@b.c");
    expect(mail.subject).toBe("Altu Draw: 1 new abuse report (3 open)");
    expect(mail.text).toContain("spam  r1");
  });
});
