// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Where new item ids come from (web: createId.ts). The engine never calls
/// a random source directly: whoever builds it passes an `IdSource`, so tests
/// and the logic vectors get `new-1`, `new-2`, … (fixtures/logic/README.md).
public typealias IdSource = () -> String

/// A new id for a board item (stroke, text box, image): 8 random bytes as 16
/// lower-case hex characters (spec/board-format.md §3).
public func createItemId() -> String { randomId() }

/// A random v4 uuid, lower case (web: `createId`): the id of a sticker, a
/// library row or a patch — the things that are rows on the server.
public func createUuid() -> String { UUID().uuidString.lowercased() }

/// `new-1`, `new-2`, … in the order they are asked for.
public func countingIdSource(prefix: String = "new-") -> IdSource {
    var count = 0
    return {
        count += 1
        return "\(prefix)\(count)"
    }
}
