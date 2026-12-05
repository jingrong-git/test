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

    private(set) var colorizer: PhotoColorizer?
    var colorizerName: String? { colorizer?.name }
    /// True when the opened photo is black and white (or sepia / single-tone).
    private(set) var isMonochrome = false

    private let restorer = PhotoRestorer()
    private var renderTask: Task<Void, Never>?
    private static let previewMaxDimension: CGFloat = 1600

    init() {
        // Pick up models bundled as PhotoEnhancer.mlpackage / Colorizer.mlpackage, if any.
        Task { [weak self] in
            let bundled = await Task.detached(priority: .utility) {
                (CoreMLEnhancer.loadBundled(), PhotoColorizer.loadBundled())
            }.value
            guard let self else { return }
            if self.enhancer == nil, let enhancer = bundled.0 { self.enhancer = enhancer }
            if self.colorizer == nil, let colorizer = bundled.1 {
                self.colorizer = colorizer
                if self.isMonochrome { self.settings.colorize = true }
            }
            self.scheduleRender()
        }
    }

    // MARK: - Loading

    func load(data: Data) async {
        let restorer = restorer
        let maxDimension = Self.previewMaxDimension
        let decoded: (full: CGImage, preview: CGImage, monochrome: Bool)? =
            await Task.detached(priority: .userInitiated) {
                guard let full = restorer.decode(data) else { return nil }
                let preview = restorer.downscaled(full, maxDimension: maxDimension)
                return (full, preview, PhotoColorizer.isMonochrome(preview, context: restorer.context))
            }.value

        guard let decoded else {
            errorMessage = "That file couldn't be opened as a photo."
            return
        }
        original = decoded.full
        previewOriginal = decoded.preview
        previewRestored = nil
        isMonochrome = decoded.monochrome
        // Colorize black-and-white photos automatically when a model is available;
        // never colorize a photo that already has colour.
        settings.colorize = decoded.monochrome && colorizer != nil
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
        } catch CoreMLEnhancer.EnhancerError.notAnImageModel {
            // Most likely the colorization model picked with the wrong button.
            await loadColorizer(from: url)
        } catch {
            errorMessage = "Couldn't load the Core ML model: \(error.localizedDescription)"
        }
    }

    func loadColorizer(from url: URL) async {
        do {
            colorizer = try await PhotoColorizer.load(from: url)
            settings.colorize = original == nil || isMonochrome
            statusMessage = "Colorization model “\(colorizer?.name ?? "")” loaded."
            scheduleRender()
        } catch {
            errorMessage = "Couldn't load the colorization model: \(error.localizedDescription)"
        }
    }

    func removeColorizer() {
        colorizer = nil
        settings.colorize = false
        scheduleRender()
    }

    func removeAIModel() {
        enhancer = nil
        scheduleRender()
    }

    func applyPreset(_ preset: RestorationSettings.Preset) {
        var next = preset.settings
        next.upscale = settings.upscale
        next.useAIModel = settings.useAIModel
        next.colorize = settings.colorize
        next.colorizeStrength = settings.colorizeStrength
        settings = next
    }

    func reset() {
        var next = RestorationSettings.standard
        next.colorize = isMonochrome && colorizer != nil
        settings = next
    }

    // MARK: - Rendering

    private func scheduleRender() {
        renderTask?.cancel()
        guard let source = previewOriginal else { return }
        let settings = settings, enhancer = enhancer, colorizer = colorizer, restorer = restorer
        isRendering = true

        renderTask = Task {
            // Debounce while a slider is being dragged.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }

            let result = await Task.detached(priority: .userInitiated) {
                restorer.restore(source, settings: settings, enhancer: enhancer,
                                 colorizer: colorizer, preview: true)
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
        let settings = settings, enhancer = enhancer, colorizer = colorizer, restorer = restorer
        return await Task.detached(priority: .userInitiated) {
            guard let restored = restorer.restore(original, settings: settings, enhancer: enhancer,
                                                  colorizer: colorizer, preview: false) else { return nil }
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
