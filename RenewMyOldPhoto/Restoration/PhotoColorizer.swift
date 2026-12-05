import CoreImage
import CoreImage.CIFilterBuiltins
import CoreML

/// Colorizes black-and-white photos with a Core ML colorization model.
///
/// Two kinds of model are supported, detected automatically:
///  * **Lab models** (e.g. "Colorful Image Colorization" ECCV16 / SIGGRAPH17
///    by Zhang et al.): input is the L channel (0…100) as a multi-array or a
///    grayscale image, output is the predicted a/b channels as a multi-array.
///  * **RGB models** (e.g. DeOldify-style networks): input is an image,
///    output is a colorized image.
///
/// The model runs at its own small resolution. Only its *colour* is kept:
/// it is scaled up and blended onto the full-resolution grayscale photo with
/// `CIColorBlendMode`, so all the original detail is preserved.
///
/// Ways to provide a model:
///  * Name it `Colorizer.mlpackage` and drop it into the RenewMyOldPhoto
///    folder in Xcode – it is bundled and loaded at launch.
///  * Or use "Load Colorization Model…" in the app.
///  * `Tools/convert_colorizer.py` converts the open-source Zhang et al. model.
final class PhotoColorizer: @unchecked Sendable {

    let name: String
    static let bundledModelName = "Colorizer"

    private let model: MLModel
    private let inputName: String
    private let inputDescription: MLFeatureDescription
    private let outputName: String
    private let inputSize: (width: Int, height: Int)

    enum ColorizerError: LocalizedError {
        case unsupportedModel(String)
        var errorDescription: String? {
            switch self {
            case .unsupportedModel(let reason): return "This doesn't look like a colorization model: \(reason)"
            }
        }
    }

    init(model: MLModel, name: String) throws {
        self.model = model
        self.name = name

        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.values.first(where: {
            $0.type == .image || $0.type == .multiArray
        }) else { throw ColorizerError.unsupportedModel("it has no image or array input.") }

        guard let output = description.outputDescriptionsByName.values.first(where: {
            $0.type == .image || $0.type == .multiArray
        }) else { throw ColorizerError.unsupportedModel("it has no image or array output.") }

        inputName = input.name
        inputDescription = input
        outputName = output.name

        if let image = input.imageConstraint {
            inputSize = (image.pixelsWide, image.pixelsHigh)
        } else if let shape = input.multiArrayConstraint?.shape.map(\.intValue), shape.count >= 2 {
            inputSize = (shape[shape.count - 1], shape[shape.count - 2])
        } else {
            inputSize = (256, 256)
        }
    }

    // MARK: - Loading

    static func loadBundled() -> PhotoColorizer? {
        guard let url = Bundle.main.url(forResource: bundledModelName, withExtension: "mlmodelc") else {
            return nil
        }
        return try? load(compiledURL: url, name: bundledModelName)
    }

    static func load(from url: URL) async throws -> PhotoColorizer {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension == "mlmodelc" {
            return try load(compiledURL: url, name: name)
        }
        let compiled = try await MLModel.compileModel(at: url)
        return try load(compiledURL: compiled, name: name)
    }

    private static func load(compiledURL: URL, name: String) throws -> PhotoColorizer {
        let configuration = MLModelConfiguration()
        // Not the Neural Engine: on it the converted Zhang et al. models return
        // a/b values far from the PyTorch reference (washed-out, wrong colours),
        // while CPU and GPU match it. The model is small, so this costs little.
        configuration.computeUnits = .cpuAndGPU
        return try PhotoColorizer(model: MLModel(contentsOf: compiledURL, configuration: configuration),
                                  name: name)
    }

    // MARK: - Colorizing

    /// Colorizes `image` and returns a full-size result.
    /// - Parameter strength: 0 keeps the grayscale photo, 1 applies the model's colour fully.
    func colorize(_ image: CIImage, strength: Double, context: CIContext) -> CIImage? {
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1 else { return nil }

        // Grayscale version of the photo (this also removes any sepia tone).
        let gray = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])

        // Shrink to the model's input size.
        let small = gray
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(inputSize.width) / extent.width,
                                               y: CGFloat(inputSize.height) / extent.height))
        let smallRect = CGRect(x: 0, y: 0, width: inputSize.width, height: inputSize.height)
        guard let smallCG = context.createCGImage(small.clampedToExtent(), from: smallRect,
                                                  format: .RGBA8,
                                                  colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else {
            return nil
        }

        guard let colorSmall = predictColor(smallCG) else { return nil }

        // Scale the colour back up to full size; colour is low-frequency so
        // a soft blur hides any blockiness from the model's low resolution.
        let scaleX = extent.width / colorSmall.extent.width
        let scaleY = extent.height / colorSmall.extent.height
        let color = colorSmall
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(max(scaleX, scaleY)) * 0.6)
            .cropped(to: extent)

        // Keep the photo's own luminance (detail), take hue & saturation from the model.
        let blend = CIFilter.colorBlendMode()
        blend.inputImage = color
        blend.backgroundImage = gray
        guard let colorized = blend.outputImage?.cropped(to: extent) else { return nil }

        guard strength < 0.999 else { return colorized }
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = gray
        mix.targetImage = colorized
        mix.time = Float(max(0, strength))
        return mix.outputImage?.cropped(to: extent)
    }

    /// Runs the model on a small sRGB image and returns its colour prediction as an RGB image.
    private func predictColor(_ image: CGImage) -> CIImage? {
        do {
            let inputValue: MLFeatureValue
            if let constraint = inputDescription.imageConstraint {
                inputValue = try MLFeatureValue(cgImage: image, constraint: constraint, options: nil)
            } else if let constraint = inputDescription.multiArrayConstraint {
                inputValue = MLFeatureValue(multiArray: try lightnessArray(from: image, shape: constraint.shape))
            } else {
                return nil
            }

            let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: inputValue])
            let result = try model.prediction(from: provider)
            guard let output = result.featureValue(for: outputName) else { return nil }

            if let buffer = output.imageBufferValue {
                return CIImage(cvPixelBuffer: buffer)
            }
            if let ab = output.multiArrayValue {
                return labImage(lightnessFrom: image, ab: ab)
            }
            return nil
        } catch {
            return nil
        }
    }

    // MARK: - Lab helpers

    /// Reads an 8-bit sRGB grayscale image as CIE L* values (0…100).
    private func lightness(of image: CGImage) -> [Float] {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [Float](repeating: 50, count: width * height) }

        return (0..<(width * height)).map { i in
            let v = Float(pixels[i * 4]) / 255
            let linear = v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
            let f = linear > 0.008856 ? cbrtf(linear) : 7.787 * linear + 16 / 116
            return 116 * f - 16
        }
    }

    private func lightnessArray(from image: CGImage, shape: [NSNumber]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape, dataType: .float32)
        let dims = shape.count
        let height = shape[dims - 2].intValue, width = shape[dims - 1].intValue
        let L = lightness(of: image)
        var index = [NSNumber](repeating: 0, count: dims)
        for y in 0..<height {
            for x in 0..<width {
                index[dims - 2] = NSNumber(value: y)
                index[dims - 1] = NSNumber(value: x)
                // CGImage rows go top-down, the same order models expect.
                array[index] = NSNumber(value: L[y * image.width + x])
            }
        }
        return array
    }

    /// Builds an RGB image from the input's L channel and the model's a/b prediction.
    private func labImage(lightnessFrom image: CGImage, ab: MLMultiArray) -> CIImage? {
        let shape = ab.shape.map(\.intValue)
        let dims = shape.count
        guard dims >= 3, shape[dims - 3] == 2 else { return nil }
        let height = shape[dims - 2], width = shape[dims - 1]

        // Resample L to the output's size if it differs from the input's.
        let lSource = lightness(of: image)
        func L(_ x: Int, _ y: Int) -> Float {
            let sx = min(image.width - 1, x * image.width / width)
            let sy = min(image.height - 1, y * image.height / height)
            return lSource[sy * image.width + sx]
        }

        // Some exports output normalised a/b (−1…1) instead of raw values (≈ −110…110).
        var index = [NSNumber](repeating: 0, count: dims)
        func value(_ channel: Int, _ x: Int, _ y: Int) -> Float {
            index[dims - 3] = NSNumber(value: channel)
            index[dims - 2] = NSNumber(value: y)
            index[dims - 1] = NSNumber(value: x)
            return ab[index].floatValue
        }
        var maxMagnitude: Float = 0
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) {
                maxMagnitude = max(maxMagnitude, abs(value(0, x, y)), abs(value(1, x, y)))
            }
        }
        let abScale: Float = maxMagnitude <= 1.5 ? 110 : 1

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = Self.labToSRGB(L(x, y), value(0, x, y) * abScale, value(1, x, y) * abScale)
                let o = (y * width + x) * 4
                pixels[o] = r; pixels[o + 1] = g; pixels[o + 2] = b
            }
        }

        // Same row order as the input CGImage, so CIImage(cgImage:) orients it correctly.
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: width * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg)
    }

    static func labToSRGB(_ L: Float, _ a: Float, _ b: Float) -> (UInt8, UInt8, UInt8) {
        let fy = (L + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        func inverse(_ t: Float) -> Float {
            let t3 = t * t * t
            return t3 > 0.008856 ? t3 : (t - 16 / 116) / 7.787
        }
        let X = 0.95047 * inverse(fx), Y = inverse(fy), Z = 1.08883 * inverse(fz)
        let rl = 3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z
        let gl = -0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z
        let bl = 0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z
        func encode(_ c: Float) -> UInt8 {
            let clamped = min(max(c, 0), 1)
            let s = clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * powf(clamped, 1 / 2.4) - 0.055
            return UInt8(min(max(s * 255, 0), 255).rounded())
        }
        return (encode(rl), encode(gl), encode(bl))
    }

    // MARK: - Detecting black-and-white photos

    /// True when the photo is black and white, including sepia or other
    /// single-tone prints: every pixel's tint is close to one shared tint.
    static func isMonochrome(_ image: CGImage, context: CIContext) -> Bool {
        let size = 64
        let source = CIImage(cgImage: image)
        let scaled = source.transformed(by: CGAffineTransform(
            scaleX: CGFloat(size) / source.extent.width, y: CGFloat(size) / source.extent.height))
        var pixels = [Float](repeating: 0, count: size * size * 4)
        context.render(scaled, toBitmap: &pixels, rowBytes: size * 16,
                       bounds: CGRect(x: 0, y: 0, width: size, height: size),
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))

        // Chroma of each pixel, grouped by brightness. A toned print's tint can
        // change with brightness (sepia is strongest in the midtones), but at
        // any one brightness every pixel has the same tint.
        let bins = 16
        var sumCb = [Float](repeating: 0, count: bins), sumCr = sumCb, count = sumCb
        var samples: [(bin: Int, cb: Float, cr: Float)] = []
        samples.reserveCapacity(size * size)
        for i in 0..<(size * size) {
            let r = pixels[i * 4], g = pixels[i * 4 + 1], b = pixels[i * 4 + 2]
            let y = 0.299 * r + 0.587 * g + 0.114 * b
            let cb = b - y, cr = r - y
            let bin = min(bins - 1, max(0, Int(y * Float(bins))))
            samples.append((bin, cb, cr))
            sumCb[bin] += cb; sumCr[bin] += cr; count[bin] += 1
        }
        var deviation: Float = 0
        for s in samples {
            let n = count[s.bin]
            deviation += hypotf(s.cb - sumCb[s.bin] / n, s.cr - sumCr[s.bin] / n)
        }
        guard deviation / Float(samples.count) < 0.02 else { return false }

        // …and those tints must share one hue (sepia goes brown → yellow,
        // a cyanotype stays blue). A colour photo whose colour follows its
        // brightness, like dark-blue sea and pale-yellow sand, fails this.
        var hues: [Float] = []
        for bin in 0..<bins where count[bin] > Float(samples.count) / 200 {
            let cb = sumCb[bin] / count[bin], cr = sumCr[bin] / count[bin]
            if hypotf(cb, cr) > 0.01 { hues.append(atan2f(cr, cb)) }
        }
        var spread: Float = 0
        for a in hues {
            for b in hues {
                let d = abs(a - b)
                spread = max(spread, min(d, 2 * .pi - d))
            }
        }
        return spread < 45 * .pi / 180
    }
}
