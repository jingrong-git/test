import CoreImage
import CoreML
import Vision

/// Runs any Core ML *image-to-image* model (for example a super-resolution
/// or photo-restoration model such as Real-ESRGAN converted with
/// coremltools) over a photo.
///
/// Large photos are split into tiles that match the model's input size,
/// so the model sees full-resolution detail; the tiles are then stitched
/// back together.
///
/// Ways to provide a model:
///  * Drop a model named `PhotoEnhancer.mlpackage` (or `.mlmodel`) into the
///    RenewMyOldPhoto folder in Xcode – it is bundled and loaded at launch.
///  * Or use "Load AI Model…" in the app to pick a model file at runtime.
final class CoreMLEnhancer: @unchecked Sendable {

    let name: String
    private let visionModel: VNCoreMLModel
    private let tileSize: CGSize

    static let bundledModelName = "PhotoEnhancer"

    enum EnhancerError: LocalizedError {
        /// The model doesn't output an image (a colorization model outputs a/b arrays).
        case notAnImageModel
        var errorDescription: String? { "This model doesn't output an image." }
    }

    init(model: MLModel, name: String) throws {
        guard model.modelDescription.outputDescriptionsByName.values.contains(where: { $0.type == .image }) else {
            throw EnhancerError.notAnImageModel
        }
        self.name = name
        self.visionModel = try VNCoreMLModel(for: model)
        let constraint = model.modelDescription.inputDescriptionsByName.values
            .compactMap(\.imageConstraint).first
        let width = constraint?.pixelsWide ?? 512
        let height = constraint?.pixelsHigh ?? 512
        self.tileSize = CGSize(width: max(width, 64), height: max(height, 64))
    }

    /// Loads the model bundled with the app, if there is one.
    static func loadBundled() -> CoreMLEnhancer? {
        guard let url = Bundle.main.url(forResource: bundledModelName, withExtension: "mlmodelc") else {
            return nil
        }
        return try? load(compiledURL: url)
    }

    /// Loads a `.mlmodel`, `.mlpackage` or compiled `.mlmodelc` picked by the user.
    static func load(from url: URL) async throws -> CoreMLEnhancer {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        if url.pathExtension == "mlmodelc" {
            return try load(compiledURL: url, name: url.deletingPathExtension().lastPathComponent)
        }
        let compiled = try await MLModel.compileModel(at: url)
        return try load(compiledURL: compiled, name: url.deletingPathExtension().lastPathComponent)
    }

    private static func load(compiledURL: URL, name: String? = nil) throws -> CoreMLEnhancer {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all   // GPU + Apple Neural Engine
        let model = try MLModel(contentsOf: compiledURL, configuration: configuration)
        return try CoreMLEnhancer(model: model,
                                  name: name ?? compiledURL.deletingPathExtension().lastPathComponent)
    }

    /// Returns the enhanced image (possibly larger than the input), or nil on failure.
    func enhance(_ image: CGImage, context: CIContext) -> CGImage? {
        let source = CIImage(cgImage: image).clampedToExtent()
        let width = image.width, height = image.height
        let tileW = Int(tileSize.width), tileH = Int(tileSize.height)

        var result = CIImage.empty()
        var scale: CGFloat = 1

        for y in stride(from: 0, to: height, by: tileH) {
            for x in stride(from: 0, to: width, by: tileW) {
                let tileRect = CGRect(x: x, y: y, width: tileW, height: tileH)
                let tile = source.cropped(to: tileRect)
                    .transformed(by: CGAffineTransform(translationX: CGFloat(-x), y: CGFloat(-y)))
                guard let tileImage = context.createCGImage(
                    tile, from: CGRect(x: 0, y: 0, width: tileW, height: tileH)) else { return nil }

                let request = VNCoreMLRequest(model: visionModel)
                request.imageCropAndScaleOption = .scaleFill
                let handler = VNImageRequestHandler(cgImage: tileImage, options: [:])
                do { try handler.perform([request]) } catch { return nil }

                guard let observation = request.results?.first as? VNPixelBufferObservation else {
                    return nil   // not an image-to-image model
                }
                let output = CIImage(cvPixelBuffer: observation.pixelBuffer)
                scale = output.extent.width / CGFloat(tileW)
                let placed = output.transformed(
                    by: CGAffineTransform(translationX: CGFloat(x) * scale, y: CGFloat(y) * scale))
                result = placed.composited(over: result)
            }
        }

        let finalRect = CGRect(x: 0, y: 0,
                               width: CGFloat(width) * scale,
                               height: CGFloat(height) * scale).integral
        return context.createCGImage(result.cropped(to: finalRect), from: finalRect,
                                     format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
