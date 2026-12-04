// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import XCTest
@testable import CanvasStore

/// The account's colour preferences (spec §9.3): offline first, the last
/// write to reach the server wins. The twin of web/src/app/_lib/store/preferences.test.ts.
@MainActor
final class PreferencesTests: XCTestCase {
    private let redFirst = ColourPrefs(custom: ["#123456"], quick: ["#e4572e", "#ffffff"])

    func testStartWithTheSixQuickColours() async throws {
        let a = await Device(FakeRemote())
        XCTAssertEqual(a.account.preferences.get(), DEFAULT_COLOUR_PREFS)
        try await a.account.preferences.refresh()
        XCTAssertEqual(a.account.preferences.get(), DEFAULT_COLOUR_PREFS)
    }

    func testAChangeAppliesAtOnceIsSentAndReachesAnotherDevice() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let b = await Device(remote)
        a.account.preferences.set(redFirst)
        XCTAssertEqual(a.account.preferences.get(), redFirst)
        await a.account.preferences.lastCommit?.value
        await a.account.outbox.flush()
        XCTAssertEqual(remote.serverPreferences()?.quick_colours, ["#e4572e", "#ffffff"])
        try await b.account.preferences.refresh()
        XCTAssertEqual(b.account.preferences.get(), redFirst)
    }

    func testOfflineChangesSurviveARestartAndAreSentLater() async throws {
        let remote = FakeRemote()
        let db = MemoryDb()
        remote.setOffline(true)
        var a = await Device(remote, db: db)
        a.account.preferences.set(ColourPrefs(custom: [], quick: ["#2563eb"]))
        a.account.preferences.set(redFirst)
        await a.account.preferences.lastCommit?.value
        XCTAssertNil(remote.serverPreferences())
        a.account.dispose()
        a = await Device(remote, db: db)
        XCTAssertEqual(a.account.preferences.get(), redFirst)
        // The server's (missing) row does not undo the waiting change.
        remote.setOffline(false)
        try await a.account.preferences.refresh()
        XCTAssertEqual(a.account.preferences.get(), redFirst)
        await a.account.outbox.flush()
        XCTAssertEqual(remote.serverPreferences()?.quick_colours, ["#e4572e", "#ffffff"])
    }

    func testAnUnsentChangeIsNotOverwrittenByTheServer() async throws {
        let remote = FakeRemote()
        let a = await Device(remote)
        let b = await Device(remote)
        b.account.preferences.set(ColourPrefs(custom: [], quick: ["#2e7d32"]))
        await b.account.preferences.lastCommit?.value
        await b.account.outbox.flush()
        remote.setOffline(true)
        a.account.preferences.set(redFirst)
        await a.account.preferences.lastCommit?.value
        remote.setOffline(false)
        try await a.account.preferences.refresh()
        XCTAssertEqual(a.account.preferences.get(), redFirst)
        await a.account.outbox.flush()
        try await b.account.preferences.refresh()
        XCTAssertEqual(b.account.preferences.get(), redFirst)
    }
}
