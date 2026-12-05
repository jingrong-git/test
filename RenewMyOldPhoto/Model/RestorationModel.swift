import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class RestorationModel {

    /// Full-resolution original, used for export.
    private(set) var original: CGImage?
    /// Downscaled copy of the original shown in the editor.
    private(set) var previewOriginal: CGImage?
    /// Restored version of `previewOriginal`.
    private(set) var previewRestored: CGImage?

    var settings = RestorationSettings.standard {
        didSet { if settings != oldValue { scheduleRender() } }
    }

    private(set) var isRendering = false
    private(set) var isExporting = false
    var errorMessage: String?
    var statusMessage: String?

    private(set) var enhancer: CoreMLEnhancer?
    var aiModelName: String? { enhancer?.name }

    private let restorer = PhotoRestorer()
    private var renderTask: Task<Void, Never>?
    private static let previewMaxDimension: CGFloat = 1600

    init() {
        // Pick up a model bundled as PhotoEnhancer.mlpackage, if any.
        Task { [weak self] in
            let bundled = await Task.detached(priority: .utility) { CoreMLEnhancer.loadBundled() }.value
            guard let self, let bundled, self.enhancer == nil else { return }
            self.enhancer = bundled
            self.scheduleRender()
        }
    }

    // MARK: - Loading

    func load(data: Data) async {
        let restorer = restorer
        let maxDimension = Self.previewMaxDimension
        let decoded: (full: CGImage, preview: CGImage)? = await Task.detached(priority: .userInitiated) {
            guard let full = restorer.decode(data) else { return nil }
            return (full, restorer.downscaled(full, maxDimension: maxDimension))
        }.value

        guard let decoded else {
            errorMessage = "That file couldn't be opened as a photo."
            return
        }
        original = decoded.full
        previewOriginal = decoded.preview
        previewRestored = nil
        scheduleRender()
    }

    func load(fileURL url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            await load(data: data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadAIModel(from url: URL) async {
        do {
            enhancer = try await CoreMLEnhancer.load(from: url)
            settings.useAIModel = true
            statusMessage = "AI model “\(enhancer?.name ?? "")” loaded."
            scheduleRender()
        } catch {
            errorMessage = "Couldn't load the Core ML model: \(error.localizedDescription)"
        }
    }

    func removeAIModel() {
        enhancer = nil
        scheduleRender()
    }

    func applyPreset(_ preset: RestorationSettings.Preset) {
        var next = preset.settings
        next.upscale = settings.upscale
        next.useAIModel = settings.useAIModel
        settings = next
    }

    func reset() { settings = .standard }

    // MARK: - Rendering

    private func scheduleRender() {
        renderTask?.cancel()
        guard let source = previewOriginal else { return }
        let settings = settings, enhancer = enhancer, restorer = restorer
        isRendering = true

        renderTask = Task {
            // Debounce while a slider is being dragged.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }

            let result = await Task.detached(priority: .userInitiated) {
                restorer.restore(source, settings: settings, enhancer: enhancer, preview: true)
            }.value

            guard !Task.isCancelled else { return }
            previewRestored = result
            isRendering = false
        }
    }

    /// Restores the full-resolution photo and returns JPEG data.
    func renderFullResolution() async -> Data? {
        guard let original else { return nil }
        isExporting = true
        defer { isExporting = false }
        let settings = settings, enhancer = enhancer, restorer = restorer
        return await Task.detached(priority: .userInitiated) {
            guard let restored = restorer.restore(original, settings: settings,
                                                  enhancer: enhancer, preview: false) else { return nil }
            return restorer.jpegData(restored)
        }.value
    }

    func saveToPhotos() async {
        guard let data = await renderFullResolution() else {
            errorMessage = "The photo couldn't be rendered."
            return
        }
        do {
            try await PhotoLibrarySaver.save(data)
            statusMessage = "Saved to Photos."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
