// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Files from the places the iPad hands them over: the pasteboard, a drag
/// from another app, the photo picker and the Files picker (spec §10.1; the
/// web has the clipboard and drag-and-drop).
enum ImportSources {
    /// Whether an item is a file (a picture, a PDF, a document) and not text
    /// or a link, which drags and pastes also carry.
    static func isFile(_ provider: NSItemProvider) -> Bool {
        bestType(provider) != nil
    }

    static func isPictureOrPdf(_ provider: NSItemProvider) -> Bool {
        guard let type = bestType(provider) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    /// The representation to ask for: a PDF, else the first picture type,
    /// else the first other file type.
    static func bestType(_ provider: NSItemProvider) -> UTType? {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        if let pdf = types.first(where: { $0.conforms(to: .pdf) }) { return pdf }
        if let image = types.first(where: { $0.conforms(to: .image) }) { return image }
        return types.first {
            $0.conforms(to: .data) && !$0.conforms(to: .text) && !$0.conforms(to: .url) && !$0.identifier.hasPrefix("se.altu.")
                && !$0.identifier.hasPrefix("com.apple.") && !$0.isDynamic
        }
    }

    /// Read every file item, in order; `done` is called on the main thread.
    static func load(_ providers: [NSItemProvider], fallbackName: String, done: @escaping ([ImportFile]) -> Void) {
        var slots = [ImportFile?](repeating: nil, count: providers.count)
        let group = DispatchGroup()
        let lock = NSLock()
        for (index, provider) in providers.enumerated() {
            guard let type = bestType(provider) else { continue }
            group.enter()
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                defer { group.leave() }
                guard let data else { return }
                var name = provider.suggestedName ?? fallbackName
                if let ext = type.preferredFilenameExtension, (name as NSString).pathExtension.isEmpty { name += ".\(ext)" }
                lock.lock()
                slots[index] = ImportFile(name: name, type: type.preferredMIMEType ?? "", data: data)
                lock.unlock()
            }
        }
        group.notify(queue: .main) { done(slots.compactMap { $0 }) }
    }

    /// Files at URLs (the Files picker hands over copies).
    static func load(_ urls: [URL]) -> [ImportFile] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return nil }
            let type = UTType(filenameExtension: url.pathExtension)
            return ImportFile(name: url.lastPathComponent, type: type?.preferredMIMEType ?? "", data: data)
        }
    }
}

/// The photo picker and the Files picker. The photo picker runs outside the
/// app and hands over only what is chosen, so it needs no photo permission.
final class ImportPickers: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private let onFiles: ([ImportFile]) -> Void

    init(onFiles: @escaping ([ImportFile]) -> Void) {
        self.onFiles = onFiles
    }

    func presentPhotos(from presenter: UIViewController) {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 0
        configuration.selection = .ordered
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func presentFiles(from presenter: UIViewController) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        if results.isEmpty { return }
        ImportSources.load(results.map(\.itemProvider), fallbackName: "Photo", done: onFiles)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        onFiles(ImportSources.load(urls))
    }
}
