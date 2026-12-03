// SPDX-License-Identifier: AGPL-3.0-or-later

/// Typing sticker numbers on the board (spec §11): a digit that could still
/// become a longer number waits 600 ms for the next one.
/// Mirrors web/src/app/_lib/board/stickerKeys.ts.

public let STICKER_DIGIT_WAIT_MS = 600.0

public final class StickerDigits {
    private var buffer = ""
    private var timer: Int?
    private let numbers: () -> [Int]
    private let place: (Int) -> Void
    private let clock: EngineClock

    public init(numbers: @escaping () -> [Int], place: @escaping (Int) -> Void, clock: EngineClock) {
        self.numbers = numbers
        self.place = place
        self.clock = clock
    }

    public func press(_ digit: Int) {
        let names = numbers().map(String.init)
        func continues(_ prefix: String) -> Bool { names.contains { $0.hasPrefix(prefix) } }
        func longer(_ prefix: String) -> Bool { names.contains { $0.count > prefix.count && $0.hasPrefix(prefix) } }

        stopTimer()
        var next = buffer + String(digit)
        if !continues(next) {
            commit()
            next = String(digit)
            if !continues(next) { return }
        }
        buffer = next
        if longer(next) {
            timer = clock.setTimeout(STICKER_DIGIT_WAIT_MS) { [weak self] in
                self?.timer = nil
                self?.commit()
            }
        } else {
            commit()
        }
    }

    public func reset() {
        stopTimer()
        buffer = ""
    }

    private func commit() {
        let value = buffer
        buffer = ""
        guard !value.isEmpty, let number = Int(value) else { return }
        if numbers().contains(number) { place(number) }
    }

    private func stopTimer() {
        if let timer { clock.clearTimeout(timer) }
        timer = nil
    }
}
