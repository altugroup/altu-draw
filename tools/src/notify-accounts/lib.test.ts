// SPDX-License-Identifier: AGPL-3.0-or-later

// node --test src/notify-accounts/lib.test.ts  (pnpm --filter @altu-canvas/tools test)

import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  createPacer,
  isAppleRelay,
  isTemporaryFailure,
  listAccountAddresses,
  maskAddress,
  parseArgs,
  parseSentLog,
  pendingAddresses,
  sentLogHeader,
  sentLogLine,
  type AuthUser,
} from "./lib.ts";

const confirmed = (email: string): AuthUser => ({ email, email_confirmed_at: "2026-12-01T00:00:00Z" });

/** A fake admin API over `all`, recording which pages were asked for. */
function fakeApi(all: AuthUser[]) {
  const calls: Array<[number, number]> = [];
  const fetchPage = async (page: number, perPage: number) => {
    calls.push([page, perPage]);
    return all.slice((page - 1) * perPage, page * perPage);
  };
  return { calls, fetchPage };
}

describe("listAccountAddresses", () => {
  it("reads every page until a short one", async () => {
    const users = Array.from({ length: 7 }, (_, i) => confirmed(`u${i}@example.com`));
    const api = fakeApi(users);
    const result = await listAccountAddresses(api.fetchPage, { perPage: 3 });
    assert.deepEqual(api.calls, [[1, 3], [2, 3], [3, 3]]);
    assert.equal(result.addresses.length, 7);
    assert.equal(result.users, 7);
  });

  it("asks for one more (empty) page when the last page is exactly full", async () => {
    const api = fakeApi(Array.from({ length: 6 }, (_, i) => confirmed(`u${i}@example.com`)));
    const result = await listAccountAddresses(api.fetchPage, { perPage: 3 });
    assert.deepEqual(api.calls.map(([page]) => page), [1, 2, 3]);
    assert.equal(result.addresses.length, 6);
  });

  it("handles no users at all", async () => {
    const result = await listAccountAddresses(fakeApi([]).fetchPage, { perPage: 3 });
    assert.deepEqual(result, { addresses: [], skipped: 0, users: 0 });
  });

  it("lower-cases, de-duplicates and sorts", async () => {
    const api = fakeApi([confirmed("B@Example.com"), confirmed("a@example.com"), confirmed(" b@example.com ")]);
    const { addresses } = await listAccountAddresses(api.fetchPage);
    assert.deepEqual(addresses, ["a@example.com", "b@example.com"]);
  });

  it("skips users without an address, unconfirmed and anonymous ones", async () => {
    const api = fakeApi([
      confirmed("ok@example.com"),
      { email: "new@example.com", email_confirmed_at: null },
      { email: null, email_confirmed_at: "2026-12-01T00:00:00Z" },
      { email: "", email_confirmed_at: "2026-12-01T00:00:00Z" },
      { email: "anon@example.com", email_confirmed_at: "x", is_anonymous: true },
      confirmed("not an address"),
    ]);
    const result = await listAccountAddresses(api.fetchPage);
    assert.deepEqual(result.addresses, ["ok@example.com"]);
    assert.equal(result.skipped, 5);
    const all = await listAccountAddresses(api.fetchPage, { includeUnconfirmed: true });
    assert.deepEqual(all.addresses, ["new@example.com", "ok@example.com"]);
  });

  it("gives up on an API that never returns a short page", async () => {
    const endless = async (_page: number, perPage: number) => Array.from({ length: perPage }, () => confirmed("x@example.com"));
    await assert.rejects(listAccountAddresses(endless, { maxPages: 4, perPage: 2 }), /4 full pages/);
  });
});

describe("the sent log", () => {
  const t = new Date("2026-12-03T10:00:00Z");

  it("round-trips lines and ignores comments and blank lines", () => {
    const text = sentLogHeader("Terms change", t) + sentLogLine("A@Example.com", t) + "\n" + sentLogLine("b@example.com", t);
    assert.deepEqual([...parseSentLog(text)], ["a@example.com", "b@example.com"]);
  });

  it("accepts bare addresses and CRLF", () => {
    assert.deepEqual([...parseSentLog("c@example.com\r\n# note\r\n")], ["c@example.com"]);
  });

  it("keeps the subject header on one line", () => {
    assert.equal(sentLogHeader("a\nb", t).split("\n")[0], "# notify-accounts: a b");
  });

  it("resumes: a rerun sends only what the log lacks, in order", () => {
    const all = ["a@example.com", "b@example.com", "c@example.com", "d@example.com"];
    const log = sentLogLine("b@example.com", t) + sentLogLine("A@EXAMPLE.COM", t);
    assert.deepEqual(pendingAddresses(all, parseSentLog(log)), ["c@example.com", "d@example.com"]);
    assert.deepEqual(pendingAddresses(all, parseSentLog("")), all);
  });
});

describe("createPacer", () => {
  function fakeClock() {
    let now = 0;
    const sleeps: number[] = [];
    return {
      clock: { now: () => now, sleep: async (ms: number) => { sleeps.push(ms); now += ms; } },
      advance: (ms: number) => { now += ms; },
      sleeps,
    };
  }

  it("does not wait before the first message", async () => {
    const fake = fakeClock();
    await createPacer(1000, fake.clock)();
    assert.deepEqual(fake.sleeps, []);
  });

  it("spaces messages by the interval", async () => {
    const fake = fakeClock();
    const pace = createPacer(1000, fake.clock);
    await pace();
    await pace();
    await pace();
    assert.deepEqual(fake.sleeps, [1000, 1000]);
  });

  it("waits only for what is left of the interval", async () => {
    const fake = fakeClock();
    const pace = createPacer(1000, fake.clock);
    await pace();
    fake.advance(700); // sending took 700 ms
    await pace();
    fake.advance(1500); // slower than the interval: no wait
    await pace();
    assert.deepEqual(fake.sleeps, [300]);
  });

  it("an interval of 0 never waits", async () => {
    const fake = fakeClock();
    const pace = createPacer(0, fake.clock);
    await pace();
    await pace();
    assert.deepEqual(fake.sleeps, []);
  });
});

describe("isTemporaryFailure", () => {
  it("treats 4xx replies and lost connections as temporary", () => {
    assert.equal(isTemporaryFailure({ responseCode: 421 }), true);
    assert.equal(isTemporaryFailure({ responseCode: 451 }), true);
    assert.equal(isTemporaryFailure({ code: "ECONNECTION" }), true);
    assert.equal(isTemporaryFailure({ responseCode: 550 }), false);
    assert.equal(isTemporaryFailure(new Error("x")), false);
    assert.equal(isTemporaryFailure(undefined), false);
  });
});

describe("parseArgs", () => {
  const base = ["--subject", "Changes", "--body", "notice.txt"];

  it("defaults to a dry run", () => {
    const options = parseArgs(base);
    assert.equal(options.send, false);
    assert.equal(options.intervalMs, 1000);
    assert.equal(options.max, null);
  });

  it("requires a log to send for real, but not for a test message", () => {
    assert.throws(() => parseArgs([...base, "--send"]), /--log/);
    assert.equal(parseArgs([...base, "--send", "--log", "x.log"]).log, "x.log");
    assert.equal(parseArgs([...base, "--test-to", "Me@Example.com"]).testTo, "me@example.com");
  });

  it("checks values", () => {
    assert.throws(() => parseArgs(["--body", "x"]), /--subject/);
    assert.throws(() => parseArgs(["--subject", "s"]), /--body/);
    assert.throws(() => parseArgs([...base, "--max", "0"]), /--max/);
    assert.throws(() => parseArgs([...base, "--interval-ms", "-1"]), /--interval-ms/);
    assert.throws(() => parseArgs([...base, "--test-to", "nope"]), /--test-to/);
    assert.throws(() => parseArgs([...base, "--subject"]), /needs a value/);
    assert.throws(() => parseArgs([...base, "--cc", "x@example.com"]), /unknown argument/);
  });

  it("takes Reply-To from the environment unless given", () => {
    assert.equal(parseArgs(base, { MAIL_REPLY_TO: "support@altu.se" }).replyTo, "support@altu.se");
    assert.equal(parseArgs([...base, "--reply-to", "x@altu.se"], { MAIL_REPLY_TO: "support@altu.se" }).replyTo, "x@altu.se");
  });
});

describe("helpers", () => {
  it("recognises Apple relay addresses", () => {
    assert.equal(isAppleRelay("abc123@privaterelay.appleid.com"), true);
    assert.equal(isAppleRelay("someone@icloud.com"), false);
  });

  it("masks addresses for the sample", () => {
    assert.equal(maskAddress("anna@example.com"), "a…@example.com");
    assert.equal(maskAddress("broken"), "…");
  });
});
