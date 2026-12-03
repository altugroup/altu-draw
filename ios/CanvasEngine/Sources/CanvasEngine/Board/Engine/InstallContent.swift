// SPDX-License-Identifier: AGPL-3.0-or-later

/// Board content on top of the drawing core: the Select, Fill and Text
/// tools, the keys that act on content (selection delete, layers, sticker
/// numbers, T) and copy/paste. Returns the keyboard extensions.
/// Mirrors web/src/app/_lib/board/engine/installContent.ts.
func installContent(
    _ engine: BoardEngine, stickers: @escaping () -> [Sticker]
) -> (keys: KeyExtensions, digits: StickerDigits) {
    engine.registerTool(.select, selectPressHandler(engine))
    engine.registerTool(.fill, fillPressHandler(engine))
    engine.registerTool(.text, textPressHandler(engine))

    let digits = StickerDigits(
        numbers: { stickers().map(\.number) },
        place: { [unowned engine] number in
            if let sticker = stickers().first(where: { $0.number == number }) { placeSticker(engine, sticker, engine.placementPoint()) }
        },
        clock: engine.clock
    )

    var keys = KeyExtensions()
    keys.deleteSelection = { [unowned engine] in deleteSelection(engine) }
    keys.digit = { digits.press($0) }
    keys.layer = { [unowned engine] in moveActiveImageLayer(engine, $0) }
    keys.newText = { [unowned engine] in createTextAtPointer(engine) }
    return (keys, digits)
}
