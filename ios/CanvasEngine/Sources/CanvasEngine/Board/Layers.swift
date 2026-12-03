// SPDX-License-Identifier: AGPL-3.0-or-later

/// Image stacking (spec §10.4): every image is behind or in front of the ink,
/// with an explicit order inside its group.
/// Mirrors web/src/app/_lib/board/layers.ts.

private func byOrder(_ a: BoardImage, _ b: BoardImage) -> Bool {
    if a.order != b.order { return a.order < b.order }
    return utf16Less(a.id, b.id)
}

/// The images of one layer, back first.
public func imagesInLayer(_ images: [BoardImage], _ layer: ImageLayer) -> [BoardImage] {
    images.filter { $0.layer == layer }.stableSorted(by: byOrder)
}

/// Every image, back first: behind-ink images, then front images.
public func imagesBackToFront(_ images: [BoardImage]) -> [BoardImage] {
    imagesInLayer(images, .behind) + imagesInLayer(images, .front)
}

/// An order value that puts a new image at the back of `layer`.
public func backOrder(_ images: [BoardImage], _ layer: ImageLayer) -> Double {
    let group = imagesInLayer(images, layer)
    return group.first.map { $0.order - 1 } ?? 0
}

/// An order value that puts a new image at the front of `layer`.
public func frontOrder(_ images: [BoardImage], _ layer: ImageLayer) -> Double {
    let group = imagesInLayer(images, layer)
    return group.last.map { $0.order + 1 } ?? 0
}

/// Whether the image can move one step back (−1) or forward (+1). Only the
/// backmost behind-ink image can't go back, and only the frontmost front
/// image can't come forward: any other image at the edge of its group can
/// still cross the ink.
public func canMoveLayer(_ images: [BoardImage], _ id: String, _ direction: Int) -> Bool {
    guard let image = images.first(where: { $0.id == id }) else { return false }
    let group = imagesInLayer(images, image.layer)
    let index = group.firstIndex { $0.id == id } ?? -1
    if direction < 0 { return image.layer == .front || index > 0 }
    return image.layer == .behind || index < group.count - 1
}

/// The image moved one step back (−1) or forward (+1) through the stack
/// (spec §10.4). Inside a group it passes its neighbour; at the edge of a
/// group it crosses the ink: the backmost front image becomes the frontmost
/// behind-ink image, and the other way round. Only the moved image changes.
/// Returns nil when it can't move further that way.
public func moveLayer(_ images: [BoardImage], _ id: String, _ direction: Int) -> BoardImage? {
    guard var image = images.first(where: { $0.id == id }), canMoveLayer(images, id, direction) else { return nil }
    let group = imagesInLayer(images, image.layer)
    let index = group.firstIndex { $0.id == id } ?? -1
    let next = index + direction
    if next < 0 || next >= group.count {
        // Cross the ink into the other group.
        let layer: ImageLayer = image.layer == .front ? .behind : .front
        let others = images.filter { $0.id != id }
        image.order = direction < 0 ? frontOrder(others, layer) : backOrder(others, layer)
        image.layer = layer
        return image
    }
    let neighbour = group[next]
    let beyondIndex = next + direction
    let beyond = beyondIndex >= 0 && beyondIndex < group.count ? group[beyondIndex] : nil
    let order = beyond.map { (neighbour.order + $0.order) / 2 } ?? neighbour.order + Double(direction)
    // Equal orders can't be split; step a whole unit instead (ties break by id).
    if let beyond, order == neighbour.order || order == beyond.order {
        image.order = neighbour.order + Double(direction) * 0.5
    } else {
        image.order = order
    }
    return image
}
