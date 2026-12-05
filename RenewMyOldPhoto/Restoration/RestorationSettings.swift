import Foundation

/// Every knob of the restoration pipeline. Values are normalised to 0...1
/// unless stated otherwise, so the UI can use plain sliders.
struct RestorationSettings: Equatable, Sendable {

    enum ColorMode: String, CaseIterable, Identifiable, Sendable {
        case keepColor = "Keep Color"
        case blackAndWhite = "Black & White"
        case sepia = "Sepia"
        var id: String { rawValue }
    }

    // Clean-up
    var dustRemoval: Double = 0.3        // dust, specks and fine scratches
    var denoise: Double = 0.4            // film grain / scanner noise

    // Tone & colour
    var autoEnhance: Bool = true         // Apple's automatic adjustments
    var fadeRecovery: Double = 0.5       // lifts shadows, tames highlights
    var colorCastFix: Double = 0.6       // removes yellow / red / blue tint
    var vibrance: Double = 0.3           // brings back washed-out colour
    var brightness: Double = 0.0         // -0.5...0.5
    var contrast: Double = 0.0           // -0.5...0.5
    var colorMode: ColorMode = .keepColor

    // Colorization (needs a Core ML colorization model)
    var colorize: Bool = false           // add colour to black-and-white photos
    var colorizeStrength: Double = 1.0   // 0 = grayscale, 1 = full model colour

    // Detail
    var sharpen: Double = 0.4
    var upscale: Int = 1                 // 1, 2 or 4
    var useAIModel: Bool = true          // run the Core ML model if one is loaded
}

extension RestorationSettings {
    struct Preset: Identifiable {
        let name: String
        let systemImage: String
        let settings: RestorationSettings
        var id: String { name }
    }

    static let standard = RestorationSettings()

    static let presets: [Preset] = [
        Preset(name: "Gentle", systemImage: "leaf", settings: {
            var s = RestorationSettings()
            s.dustRemoval = 0.15; s.denoise = 0.2; s.fadeRecovery = 0.3
            s.colorCastFix = 0.4; s.vibrance = 0.15; s.sharpen = 0.25
            return s
        }()),
        Preset(name: "Standard", systemImage: "wand.and.stars", settings: .standard),
        Preset(name: "Heavy Damage", systemImage: "bandage", settings: {
            var s = RestorationSettings()
            s.dustRemoval = 0.8; s.denoise = 0.75; s.fadeRecovery = 0.7
            s.colorCastFix = 0.8; s.vibrance = 0.35; s.sharpen = 0.5
            return s
        }()),
        Preset(name: "Faded Color", systemImage: "paintpalette", settings: {
            var s = RestorationSettings()
            s.dustRemoval = 0.25; s.denoise = 0.35; s.fadeRecovery = 0.8
            s.colorCastFix = 0.9; s.vibrance = 0.6; s.contrast = 0.12; s.sharpen = 0.35
            return s
        }()),
        Preset(name: "Black & White", systemImage: "circle.lefthalf.filled", settings: {
            var s = RestorationSettings()
            s.dustRemoval = 0.4; s.denoise = 0.45; s.fadeRecovery = 0.6
            s.colorCastFix = 1.0; s.vibrance = 0; s.contrast = 0.1; s.sharpen = 0.45
            s.colorMode = .blackAndWhite
            return s
        }()),
    ]
}
