// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import CanvasStore
import SwiftUI
import UIKit

/// The pictures the library's cards show, decoded once for all of them, and
/// the cards' own rendered images. The bytes come from the account's files:
/// this device's copy, else the server (and are then kept on the device).
@MainActor
final class LibraryPictures: ObservableObject {
    let images = ImageStore()
    /// Bumped when a picture became available: the cards showing it repaint.
    @Published private(set) var tick = 0
    private var asked: Set<String> = []
    private var rendered: [String: (key: String, image: CGImage)] = [:]

    /// Decode the board's pictures this has not seen yet.
    func ensure(_ board: Board, _ files: AccountFiles?) {
        guard let files else { return }
        for file in board.images.map(\.file) where !images.isReady(file.hash) && !asked.contains(file.hash) {
            asked.insert(file.hash)
            let store = images
            Task.detached(priority: .utility) { [weak self] in
                let data = await files.load(file)
                let added = data.map { store.add($0, for: file.hash) } ?? false
                await MainActor.run {
                    guard let self else { return }
                    if added { self.tick &+= 1 } else { self.asked.remove(file.hash) }
                }
            }
        }
    }

    /// The card's picture, rendered once per content, size and set of pictures.
    func picture(_ id: String, _ board: Board, _ version: Int, width: Double, height: Double) -> CGImage? {
        let key = "\(version)/\(tick)/\(Int(width))x\(Int(height))"
        if let known = rendered[id], known.key == key { return known.image }
        guard let image = renderThumbnail(board, images, width: width, height: height, paper: true) else {
            rendered[id] = nil
            return nil
        }
        rendered[id] = (key, image)
        return image
    }
}

/// A small static picture of some board content, fitted to the size with a
/// margin (the web's `paintThumbnail`): pictures behind, fills, strokes,
/// pictures in front, then the text boxes as their text, without LaTeX. A
/// board (`paper`) is shown on its background, colour and pattern, at the
/// thumbnail's zoom (spec §13); an empty board shows its paper at zoom 1.
func renderThumbnail(_ source: Board, _ images: ImageStore, width: Double, height: Double, paper: Bool = false) -> CGImage? {
    guard width > 0, height > 0 else { return nil }
    let content = source.content
    let bounds = contentBounds(content)
    if bounds == nil && !paper { return nil }
    let dpr = Double(UIScreen.main.scale)
    let viewport = Viewport(dpr: dpr, height: height, width: width)
    let camera = bounds.map { fitRect($0, width, height, THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM) } ?? Camera(x: 0, y: 0, zoom: 1)
    let board = Board(images: content.images, strokes: content.strokes, texts: content.texts, background: paper ? source.background : nil)
    guard let surface = BoardRenderer(images: images).renderFlat(BoardScene(board: board, camera: camera, grid: paper, viewport: viewport))
    else { return nil }
    let light = paper && isLightColor(backgroundOf(board).color)
    TextBoxPainter().draw(content.texts, camera: camera, dpr: dpr, in: surface.context, height: surface.height) {
        layoutTextBox(text: $0.text, width: $0.width, fontSize: $0.fontSize, color: shownInk($0.color, light))
    }
    return surface.makeImage()
}

/// A board's picture on its library card (the web's `BoardThumbnail`).
struct BoardThumbnail: View {
    let id: String
    let board: Board
    let version: Int
    @ObservedObject var pictures: LibraryPictures

    var body: some View {
        GeometryReader { proxy in
            if let image = pictures.picture(id, board, version, width: proxy.size.width, height: proxy.size.height) {
                Image(decorative: image, scale: UIScreen.main.scale)
                    .resizable()
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .accessibilityHidden(true)
    }
}
