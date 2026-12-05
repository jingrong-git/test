import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

/// Restores old photos using Apple's Core Image filters, with an optional
/// Core ML step (see `CoreMLEnhancer`) for AI super-resolution / clean-up.
///
/// Pipeline:
///   1. Clean-up   – dust & scratch removal (median blend), noise reduction
///   2. AI model   – optional Core ML image-to-image model (runs on the GPU / Neural Engine)
///   2b. Colorize  – optional Core ML colorization of black-and-white photos
///   3. Tone       – Apple auto-enhance, fade recovery, colour-cast removal, vibrance
///   4. Look       – brightness / contrast, black & white or sepia
///   5. Detail     – unsharp mask, Lanczos upscaling
final class PhotoRestorer: @unchecked Sendable {   // CIContext is thread-safe

    let context = CIContext(options: [.cacheIntermediates: false])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: - Loading / saving

    /// Decodes image data (JPEG, HEIC, PNG, TIFF…) with its EXIF orientation applied.
    func decode(_ data: Data) -> CGImage? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return render(image)
    }

    /// A smaller copy used for live previews so sliders stay responsive.
    func downscaled(_ image: CGImage, maxDimension: CGFloat) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > maxDimension else { return image }
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = CIImage(cgImage: image)
        filter.scale = Float(maxDimension / longest)
        filter.aspectRatio = 1
        guard let output = filter.outputImage, let cg = render(output) else { return image }
        return cg
    }

    func jpegData(_ image: CGImage, quality: CGFloat = 0.95) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - Restoration

    /// - Parameter preview: when true, upscaling is skipped (and AI output is
    ///   scaled back down) so the preview stays fast and the same size.
    func restore(_ input: CGImage,
                 settings s: RestorationSettings,
                 enhancer: CoreMLEnhancer?,
                 colorizer: PhotoColorizer?,
                 preview: Bool) -> CGImage? {
        var image = CIImage(cgImage: input)
        let originalExtent = image.extent

        // 1. Clean-up ------------------------------------------------------
        if s.dustRemoval > 0.01 {
            image = removeDust(image, amount: s.dustRemoval)
        }
        if s.denoise > 0.01 {
            let filter = CIFilter.noiseReduction()
            filter.inputImage = image.clampedToExtent()
            filter.noiseLevel = Float(0.005 + 0.06 * s.denoise)
            filter.sharpness = 0.4
            image = filter.outputImage?.cropped(to: originalExtent) ?? image
        }

        // 2. Optional Core ML model ---------------------------------------
        var usedAIUpscale = false
        if s.useAIModel, let enhancer, let cleaned = render(image),
           let enhanced = enhancer.enhance(cleaned, context: context) {
            var aiImage = CIImage(cgImage: enhanced)
            if preview {
                // Keep the preview the same size as the input.
                let scale = originalExtent.width / aiImage.extent.width
                aiImage = aiImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            } else {
                usedAIUpscale = aiImage.extent.width > originalExtent.width * 1.2
            }
            image = aiImage
        }
        let workingExtent = image.extent

        // 2b. Colorization ----------------------------------------------------
        var colorized = false
        if s.colorize, let colorizer,
           let result = colorizer.colorize(image, strength: s.colorizeStrength, context: context) {
            image = result
            colorized = true
        }
        // A colorized photo always keeps its new colour.
        let colorMode: RestorationSettings.ColorMode = colorized ? .keepColor : s.colorMode

        // 3. Tone & colour -------------------------------------------------
        if s.colorCastFix > 0.01, !colorized {   // the colorizer already starts from neutral gray
            image = neutralizeColorCast(image, amount: s.colorCastFix)
        }
        if s.autoEnhance {
            let filters = image.autoAdjustmentFilters(options: [.redEye: false])
            for filter in filters {
                filter.setValue(image, forKey: kCIInputImageKey)
                image = filter.outputImage ?? image
            }
        }
        if s.fadeRecovery > 0.01 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            filter.shadowAmount = Float(0.8 * s.fadeRecovery)
            filter.highlightAmount = Float(1.0 - 0.35 * s.fadeRecovery)
            filter.radius = 8
            image = filter.outputImage ?? image

            // Faded prints lose their blacks; a gentle S-curve brings them back.
            let curve = CIFilter.toneCurve()
            curve.inputImage = image
            let k = Float(0.06 * s.fadeRecovery)
            curve.point0 = CGPoint(x: 0, y: 0)
            curve.point1 = CGPoint(x: 0.25, y: CGFloat(0.25 - k))
            curve.point2 = CGPoint(x: 0.5, y: 0.5)
            curve.point3 = CGPoint(x: 0.75, y: CGFloat(0.75 + k))
            curve.point4 = CGPoint(x: 1, y: 1)
            image = curve.outputImage ?? image
        }
        if s.vibrance > 0.01, colorMode == .keepColor {
            let filter = CIFilter.vibrance()
            filter.inputImage = image
            filter.amount = Float(s.vibrance)
            image = filter.outputImage ?? image
        }

        // 4. Look -----------------------------------------------------------
        let controls = CIFilter.colorControls()
        controls.inputImage = image
        controls.brightness = Float(s.brightness * 0.3)
        controls.contrast = Float(1 + s.contrast)
        controls.saturation = colorMode == .keepColor ? 1 : 0
        image = controls.outputImage ?? image

        if colorMode == .sepia {
            let sepia = CIFilter.sepiaTone()
            sepia.inputImage = image
            sepia.intensity = 0.75
            image = sepia.outputImage ?? image
        }

        // 5. Detail -----------------------------------------------------------
        if s.sharpen > 0.01 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image.clampedToExtent()
            filter.radius = 2.5
            filter.intensity = Float(0.9 * s.sharpen)
            image = filter.outputImage?.cropped(to: workingExtent) ?? image
        }

        if !preview, s.upscale > 1, !usedAIUpscale {
            let filter = CIFilter.lanczosScaleTransform()
            filter.inputImage = image
            filter.scale = Float(s.upscale)
            filter.aspectRatio = 1
            image = filter.outputImage ?? image
        }

        return render(image)
    }

    // MARK: - Steps

    /// Dust and small scratches are tiny outliers; a median filter removes
    /// them. We blend the median result back so real detail is kept.
    private func removeDust(_ source: CIImage, amount: Double) -> CIImage {
        let extent = source.extent
        var median = source.clampedToExtent()
        let passes = 1 + Int(amount * 3)
        for _ in 0..<passes {
            median = median.applyingFilter("CIMedianFilter")
        }
        let blend = CIFilter.dissolveTransition()
        blend.inputImage = source
        blend.targetImage = median.cropped(to: extent)
        blend.time = Float(min(1, amount * 1.1))
        return blend.outputImage?.cropped(to: extent) ?? source
    }

    /// "Grey world" white balance: an old print that has turned yellow, red
    /// or blue has an average colour far from neutral grey. Scale each
    /// channel so the average becomes neutral, blended by `amount`.
    private func neutralizeColorCast(_ image: CIImage, amount: Double) -> CIImage {
        let average = CIFilter.areaAverage()
        average.inputImage = image
        average.extent = image.extent
        guard let pixel = average.outputImage else { return image }

        var rgba = [Float](repeating: 0, count: 4)
        context.render(pixel, toBitmap: &rgba, rowBytes: 16,
                       bounds: CGRect(origin: pixel.extent.origin, size: CGSize(width: 1, height: 1)),
                       format: .RGBAf, colorSpace: nil)
        let (r, g, b) = (max(rgba[0], 0.001), max(rgba[1], 0.001), max(rgba[2], 0.001))
        let grey = (r + g + b) / 3

        func gain(_ channel: Float) -> CGFloat {
            let full = min(max(grey / channel, 0.5), 2.0)
            return CGFloat(1 + (full - 1) * Float(amount))
        }

        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: gain(r), y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: gain(g), z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: gain(b), w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return matrix.outputImage ?? image
    }

    private func render(_ image: CIImage) -> CGImage? {
        let rect = image.extent.integral
        guard !rect.isInfinite, rect.width > 0, rect.height > 0 else { return nil }
        return context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: sRGB)
    }
}
