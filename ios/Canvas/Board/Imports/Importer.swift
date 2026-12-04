// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import Foundation

/// Where imported pages go (web: `ImportTarget`).
enum ImportTarget {
    /// Dropped at this point (points, relative to the board).
    case drop(at: Point)
    /// Pasted or picked: continue the column below the existing content.
    case paste
}

/// The page layout for imports (spec §10.3, §20), on this device:
/// `UserDefaults` in place of the web's localStorage, under the same key and
/// in the same form (web: `importLayoutSetting.ts`).
///
/// Nothing is stored until the person chooses: the first import with more
/// than one page asks ("How should pages be laid out?") and the answer is
/// kept; later imports use it silently, and Settings changes it.
final class ImportLayoutSettings: ObservableObject {
    static let shared = ImportLayoutSettings()

    /// The stored choice, or nil before the first one.
    @Published private(set) var layout: PageLayout?
    /// An import is waiting for the person to choose.
    @Published private(set) var asking = false
    /// The imports waiting for the answer (main thread only).
    private var waiting: [(PageLayout) -> Void] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = parsePageLayout(defaults.string(forKey: IMPORT_LAYOUT_STORAGE_KEY))
    }

    /// The choice as stored now (any thread).
    var stored: PageLayout? { parsePageLayout(defaults.string(forKey: IMPORT_LAYOUT_STORAGE_KEY)) }

    /// Keep the person's choice (the question or Settings); a waiting import
    /// goes on with it. Main thread.
    func set(_ next: PageLayout) {
        defaults.set(next.rawValue, forKey: IMPORT_LAYOUT_STORAGE_KEY)
        layout = next
        finish(next)
    }

    /// The board closed while asking: the waiting import goes on with the
    /// horizontal grid, and nothing is stored (the next import asks again).
    /// Main thread.
    func cancelAsk() {
        if !waiting.isEmpty { finish(.horizontal) }
    }

    private func finish(_ answer: PageLayout) {
        asking = false
        let resolve = waiting
        waiting = []
        for done in resolve { done(answer) }
    }

    /// The layout for an import: the stored choice, or, before the first
    /// one, the person's answer to the question. Called on the import queue;
    /// waits there until the person answers.
    func layoutForImport() -> PageLayout {
        if let stored {
            DispatchQueue.main.async { if self.layout != stored { self.layout = stored } }
            return stored
        }
        let answered = DispatchSemaphore(value: 0)
        var answer = PageLayout.horizontal
        DispatchQueue.main.sync {
            waiting.append { chosen in
                answer = chosen
                answered.signal()
            }
            asking = true
        }
        answered.wait()
        return answer
    }
}

/// Adding pictures and PDFs to the board (spec §10, §19): read each file,
/// place its pages, record each file as one undo step, and report progress,
/// errors and warnings on the notice cards. The twin of
/// web/src/app/_lib/board/engine/importer.ts.
///
/// Files are read and pages rendered on a queue of their own, one import at
/// a time; the board is only touched on the main thread.
final class Importer {
    private let engine: BoardEngine
    private let files: FileStore
    private let images: ImageStore
    private let layouts: ImportLayoutSettings
    private let queue = DispatchQueue(label: "se.altu.draw.import", qos: .userInitiated)
    /// Imports started and not finished (tests).
    private(set) var running = 0
    /// The most memory the app used while importing, in bytes (measurements).
    private(set) var peakFootprint: UInt64 = 0

    init(engine: BoardEngine, files: FileStore, images: ImageStore, layouts: ImportLayoutSettings = .shared) {
        self.engine = engine
        self.files = files
        self.images = images
        self.layouts = layouts
    }

    /// The page layout for a file (spec §10.3): only a file of several pages
    /// needs one, so only such a file asks before the first choice is stored.
    private func layoutFor(pageCount: Int) -> PageLayout {
        if pageCount < 2 { return layouts.stored ?? .horizontal }
        if let stored = layouts.stored { return stored }
        // The question takes the progress card's place while it is open.
        let progress = onMain { engine.state.importProgress }
        setProgress(nil)
        let layout = layouts.layoutForImport()
        setProgress(progress)
        return layout
    }

    private func onMain<T>(_ work: () -> T) -> T {
        Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }

    private func setProgress(_ message: String?) {
        notePeak()
        onMain { engine.ui.set { $0.importProgress = message } }
    }

    private func notePeak() {
        let now = Importer.footprint()
        if now > peakFootprint { peakFootprint = now }
    }

    /// The app's memory footprint, as Xcode's gauge shows it.
    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    func resetPeak() { peakFootprint = Importer.footprint() }

    /// Only one import runs at a time; later ones wait their turn.
    func importFiles(_ list: [ImportFile], _ target: ImportTarget, completion: (() -> Void)? = nil) {
        running += 1
        queue.async { [self] in
            runImport(list, target)
            DispatchQueue.main.async {
                self.running -= 1
                completion?()
            }
        }
    }

    private func runImport(_ list: [ImportFile], _ target: ImportTarget) {
        // Nothing is added to a read-only board (spec §17.8).
        if list.isEmpty || onMain({ engine.readOnly }) { return }
        // A new import clears errors and warnings.
        onMain {
            engine.ui.set {
                $0.importError = nil
                $0.importWarnings = []
            }
        }
        var warnings: [String] = []
        var dropIndex = 0
        var pasteCursor: (pageWidth: Double, x: Double, y: Double)?
        var firstPage: BoardImage?

        for file in list {
            // The board turned read-only meanwhile: the rest is left out.
            if onMain({ engine.readOnly }) { break }
            setProgress(ImportMessages.reading(file.name))
            do {
                let read = try readFile(file)
                if read.pages.isEmpty { throw ImportError(ImportMessages.noPages(file.name)) }
                warnings += read.warnings
                let layout = layoutFor(pageCount: read.pages.count)
                notePeak()
                let added: [BoardImage] = onMain {
                    if engine.readOnly { return [] }
                    let zoom = engine.camera.zoom
                    let fallbackWidth = defaultPageWidth(engine.viewport?.width, zoom)
                    let sizes = read.pages.map { PageSize(height: $0.height, width: $0.width) }
                    let placed: [Placed]
                    switch target {
                    case .drop(let at):
                        let step = (DROP_STEP_PX * Double(dropIndex)) / zoom
                        let center = toBoard(engine.camera, at)
                        placed = placeDropped(sizes, fallbackWidth, Point(x: center.x + step, y: center.y + step), layout)
                        dropIndex += 1
                    case .paste:
                        let cursor = pasteCursor ?? pasteColumn(engine.board, fallbackWidth)
                        let grid = gridLayout(sizes, cursor.pageWidth, layout)
                        placed = offsetPlaced(grid.pages, cursor.x, cursor.y)
                        pasteCursor = (cursor.pageWidth, cursor.x, cursor.y + grid.height + GAP_RATIO * cursor.pageWidth)
                    }
                    let added = addPages(read.pages, placed) { index, count in
                        engine.ui.set {
                            $0.importProgress = count == 1 ? ImportMessages.adding(file.name) : ImportMessages.addingPage(index, count)
                        }
                    }
                    engine.setEditingText(nil)
                    engine.ui.set { $0.activeImageId = added.first?.id }
                    return added
                }
                if firstPage == nil { firstPage = added.first }
            } catch {
                let message = (error as? ImportError)?.message ?? ImportMessages.notDecodable(file.name)
                if !(error is ImportError) { NSLog("Altu Draw: import failed: \(error)") }
                onMain { engine.ui.set { $0.importError = message } }
            }
        }

        onMain {
            engine.ui.set {
                $0.importProgress = nil
                $0.importWarnings = warnings
            }
            if case .paste = target, let firstPage {
                // Centred on the first page, its top edge (and grip) kept in view.
                if let view = engine.viewport {
                    let page = Placed(height: firstPage.height, width: firstPage.width, x: firstPage.x, y: firstPage.y)
                    engine.setCamera(importCamera(page, viewWidth: view.width, viewHeight: view.height, zoom: engine.camera.zoom))
                } else {
                    engine.centerOn(Point(x: firstPage.x + firstPage.width / 2, y: firstPage.y + firstPage.height / 2))
                }
            }
        }
    }

    private func readFile(_ file: ImportFile) throws -> (pages: [ImportedPage], warnings: [String]) {
        switch fileKind(name: file.name, type: file.type) {
        case .pdf:
            let result = try PdfImport.importPdf(file, files: files, images: images) { setProgress($0) }
            return (result.pages, result.warnings)
        case .image:
            return ([try ImageImport.importImage(file, files: files, images: images)], [])
        case .other:
            throw ImportError(ImportMessages.unsupported(file.name))
        }
    }

    /// One image box per page, behind the ink: each new page goes to the
    /// back of that group, so later pages sit behind earlier ones. One undo
    /// step.
    private func addPages(_ pages: [ImportedPage], _ placed: [Placed], _ onProgress: (Int, Int) -> Void) -> [BoardImage] {
        var existing = engine.board.images
        var added: [BoardImage] = []
        for (index, page) in pages.enumerated() {
            onProgress(index + 1, pages.count)
            let box = placed[index]
            let image = BoardImage(
                file: page.file, height: box.height, id: engine.createId(), layer: .behind, order: backOrder(existing, .behind),
                width: box.width, x: box.x, y: box.y
            )
            existing.append(image)
            added.append(image)
        }
        var next = engine.board
        next.images += added
        engine.commit(next)
        return added
    }
}
