// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
@testable import CanvasEngine

/// Pan momentum and the soft start of a finger pan (spec §2.2.1): the twin
/// of web/src/test/logic/fns/momentum.ts.

private func runPanMomentum(_ i: JSON) throws -> JSON {
    let m = PanMomentum()
    var steps: [JSON] = []
    for op in try i.list("ops") {
        var returned: JSON = .null
        switch try op.str("op") {
        case "track": m.track(try op.num("t"), try Point(op.get("position")))
        case "clear": m.clear()
        case "release": returned = .bool(m.release(try op.num("t")))
        case "frame": returned = m.frame(try op.num("t"))?.json ?? .null
        case "stop": m.stop()
        default: throw JSON.AccessError(description: "PanMomentum: unknown op")
        }
        steps.append(["gliding": .bool(m.gliding), "returned": returned])
    }
    return ["steps": .array(steps)]
}

let MOMENTUM_LOGIC_FNS: [String: LogicFn] = {
    var fns: [String: LogicFn] = [:]
    fns["momentum.constants"] = { _ in
        [
            "DECAY_PER_MS": .out(MOMENTUM.DECAY_PER_MS), "EASE_IN_GAIN": .out(MOMENTUM.EASE_IN_GAIN),
            "EASE_IN_PX": .out(MOMENTUM.EASE_IN_PX), "MAX_RELEASE_SPEED": .out(MOMENTUM.MAX_RELEASE_SPEED),
            "MIN_RELEASE_SPEED": .out(MOMENTUM.MIN_RELEASE_SPEED), "SAMPLE_WINDOW_MS": .out(MOMENTUM.SAMPLE_WINDOW_MS),
            "STILL_MS": .out(MOMENTUM.STILL_MS), "STOP_SPEED": .out(MOMENTUM.STOP_SPEED),
        ]
    }
    fns["momentum.releaseVelocity"] = { i in
        let samples = try i.list("samples").map { PanSample(t: try $0.num("t"), x: try $0.num("x"), y: try $0.num("y")) }
        return releaseVelocity(samples, try i.num("releaseAt")).json
    }
    fns["momentum.glideStart"] = { i in glideStart(try Point(i.get("velocity")))?.json ?? .null }
    fns["momentum.momentumStep"] = { i in
        let step = momentumStep(try Point(i.get("velocity")), try i.num("dtMs"))
        return ["dx": .out(step.dx), "dy": .out(step.dy), "velocity": step.velocity?.json ?? .null]
    }
    fns["momentum.glideDistance"] = { i in .out(glideDistance(try Point(i.get("velocity")))) }
    fns["momentum.easeInPan"] = { i in easeInPan(try i.num("dx"), try i.num("dy")).json }
    fns["momentum.PanMomentum"] = runPanMomentum
    return fns
}()
