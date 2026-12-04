// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// The sign-in code field (spec §17.1): the twin of
/// web/src/test/logic/fns/signIn.ts.
let SIGN_IN_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]
    fns["signIn.codeAfterInput"] = { i in
        .string(codeAfterInput(try i.str("previous"), try i.str("typed")))
    }
    return fns
}()
