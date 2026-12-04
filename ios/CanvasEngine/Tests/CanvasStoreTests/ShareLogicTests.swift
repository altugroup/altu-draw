// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import CanvasStore

/// The pure sharing rules (collaboration §1.2, §1.3, §1.9, §2.1, §3.4) until
/// fixtures/logic/share vectors exist for them.
final class ShareLogicTests: XCTestCase {
    func testNormaliseEmail() {
        XCTAssertEqual(normaliseEmail("  Anna.Lind+x@Example.COM "), "anna.lind+x@example.com")
        XCTAssertEqual(normaliseEmail("A\u{030A}sa@example.se"), "\u{00E5}sa@example.se")
        for bad in ["", "anna", "anna@", "@example.com", "anna@example", "an na@example.com", "anna@@example.com", "anna@.example.com",
                    "anna@example..com", "anna@example."]
        {
            XCTAssertNil(normaliseEmail(bad), bad)
        }
    }

    func testItemUrls() throws {
        let id = "3F2E0000-0000-4000-8000-000000000001"
        let key = "Zq0b7Wm1xR4tYc9LpE2sAg"
        XCTAssertEqual(itemUrl("https://draw.altu.se", SharedLink(kind: .board, id: id, key: key)), "https://draw.altu.se/c/\(id.lowercased())#k=\(key)")
        XCTAssertEqual(itemUrl("https://draw.altu.se/", SharedLink(kind: .folder, id: id)), "https://draw.altu.se/app?folder=\(id.lowercased())")
        let board = try XCTUnwrap(parseItemUrl(URL(string: "https://draw.altu.se/c/\(id)#k=\(key)")!))
        XCTAssertEqual(board, SharedLink(kind: .board, id: id.lowercased(), key: key))
        let folder = try XCTUnwrap(parseItemUrl(URL(string: "https://x.example/app?folder=\(id)")!))
        XCTAssertEqual(folder, SharedLink(kind: .folder, id: id.lowercased()))
        // A malformed key is dropped; the link still opens for members.
        XCTAssertEqual(parseItemUrl(URL(string: "https://x.example/c/\(id)#k=short")!)?.key, nil)
        XCTAssertNil(parseItemUrl(URL(string: "https://x.example/c/not-a-uuid")!))
        XCTAssertNil(parseItemUrl(URL(string: "https://x.example/settings")!))
    }

    func testInitialsAndColours() {
        XCTAssertEqual(initials("Anna Lind"), "AL")
        XCTAssertEqual(initials("anna"), "A")
        XCTAssertEqual(initials("Åsa-Britt Ek"), "ÅE")
        XCTAssertEqual(initials("  bo   von  ek "), "BE")
        XCTAssertEqual(fnv1a32(""), 0x811c_9dc5)
        XCTAssertEqual(fnv1a32("a"), 0xe40c_292c)
        XCTAssertTrue((0..<8).contains(defaultColour("3F2E0000-0000-4000-8000-000000000001")))
        XCTAssertEqual(defaultColour("ABC"), defaultColour("abc"))
        XCTAssertEqual(cleanDisplayName("  Anna  "), "Anna")
        XCTAssertNil(cleanDisplayName("   "))
        XCTAssertNil(cleanDisplayName(String(repeating: "x", count: 41)))
    }

    func testSharedPageSortAndMarks() {
        func entry(_ id: String, shared: Double, opened: Double?) -> SharedEntry {
            SharedEntry(
                nodeId: id, kind: .canvas, title: id, role: .viewer, ownerId: "o", sharedAt: isoString(shared),
                openedAt: opened.map { isoString($0) }, lastOpenedAt: opened.map { isoString($0) }
            )
        }
        let entries = [entry("a", shared: 1000, opened: nil), entry("b", shared: 2000, opened: 5000), entry("c", shared: 3000, opened: 9000),
                       entry("d", shared: 4000, opened: nil)]
        XCTAssertEqual(sortShared(entries, .lastOpened).map(\.nodeId), ["c", "b", "d", "a"])
        XCTAssertEqual(sortShared(entries, .dateShared).map(\.nodeId), ["d", "c", "b", "a"])
        var paused = entries[0]
        paused.state = "paused"
        paused.setAside = true
        XCTAssertEqual(sharedMarks(paused), [.new, .paused, .notSaved])
        XCTAssertEqual(sharedMarks(entries[1]), [])
    }

    func testErrorCodes() {
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "board_view_only", "PT403")), .viewOnly)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "sharing_paused", "PT403")), .paused)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "owner_only", "PT403")), .ownerOnly)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "plan_required_sharing", "PT402")), .planRequired)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "board_full", "PT409")), .full)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "profile_required", "PT428")), .profileRequired)
        XCTAssertEqual(ShareError.of(RemoteError(.rejected, "not found", "P0002")), .notFound)
        XCTAssertEqual(ShareError.of(RemoteError(.offline, "Failed to fetch")), .offline)
        XCTAssertTrue(duplicateFits(canvases: 2, used: 1, limit: 3))
        XCTAssertFalse(duplicateFits(canvases: 3, used: 1, limit: 3))
        XCTAssertTrue(duplicateFits(canvases: 99, used: 1, limit: nil))
    }
}
