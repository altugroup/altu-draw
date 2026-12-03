// SPDX-License-Identifier: AGPL-3.0-or-later

/// The shared logic-vector functions the iPad engine does not run yet, each
/// with the phase of docs/PLAN.md that ports it. **This list only shrinks.**
/// `LogicVectorsTests` fails when a `shared` function in
/// fixtures/logic/index.json is neither registered in `LOGIC_FNS` nor listed
/// here, and when an entry here is registered or no longer in the index.
let PENDING_LOGIC_FNS: [String: Int] = [:]
