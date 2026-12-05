import SwiftUI
import UniformTypeIdentifiers

/// All restoration settings, grouped like the pipeline runs them.
struct ControlsView: View {
    @Environment(RestorationModel.self) private var model
    /// Which kind of Core ML model the file picker is choosing.
    private enum ModelKind { case enhancer, colorizer }
    @State private var importingModel: ModelKind = .enhancer
    @State private var showingModelImporter = false

    var body: some View {
        @Bindable var model = model

        Form {
            Section("Presets") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(RestorationSettings.presets) { preset in
                            Button {
                                withAnimation { model.applyPreset(preset) }
                            } label: {
                                Label(preset.name, systemImage: preset.systemImage)
                                    .font(.callout)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section {
                AdjustmentSlider("Dust & Scratches", systemImage: "sparkles",
                                 value: $model.settings.dustRemoval)
                AdjustmentSlider("Grain & Noise", systemImage: "circle.dotted",
                                 value: $model.settings.denoise)
            } header: {
                Text("Clean Up")
            }

            colorizeSection

            Section {
                Toggle(isOn: $model.settings.autoEnhance) {
                    Label("Apple Auto Enhance", systemImage: "wand.and.stars")
                }
                AdjustmentSlider("Fade Recovery", systemImage: "sun.max",
                                 value: $model.settings.fadeRecovery)
                AdjustmentSlider("Remove Color Cast", systemImage: "drop.halffull",
                                 value: $model.settings.colorCastFix)
                AdjustmentSlider("Vibrance", systemImage: "paintpalette",
                                 value: $model.settings.vibrance)
                    .disabled(model.settings.colorMode != .keepColor && !model.settings.colorize)
                AdjustmentSlider("Brightness", systemImage: "light.max",
                                 value: $model.settings.brightness, range: -0.5...0.5)
                AdjustmentSlider("Contrast", systemImage: "circle.righthalf.filled",
                                 value: $model.settings.contrast, range: -0.5...0.5)
                Picker(selection: $model.settings.colorMode) {
                    ForEach(RestorationSettings.ColorMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                } label: {
                    Label("Look", systemImage: "camera.filters")
                }
                // A colorized photo always keeps its colour.
                .disabled(model.settings.colorize && model.colorizerName != nil)
            } header: {
                Text("Tone & Color")
            }

            Section {
                AdjustmentSlider("Sharpen", systemImage: "triangle",
                                 value: $model.settings.sharpen)
                Picker(selection: $model.settings.upscale) {
                    Text("Original").tag(1)
                    Text("2×").tag(2)
                    Text("4×").tag(4)
                } label: {
                    Label("Export Size", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            } header: {
                Text("Detail")
            } footer: {
                Text("Upscaling is applied when you save or export.")
            }

            Section {
                if let name = model.aiModelName {
                    Toggle(isOn: $model.settings.useAIModel) {
                        Label(name, systemImage: "brain")
                    }
                    Button("Remove Model", role: .destructive) { model.removeAIModel() }
                } else {
                    Button {
                        importingModel = .enhancer
                        showingModelImporter = true
                    } label: {
                        Label("Load Enhancement Model…", systemImage: "brain")
                    }
                }
            } header: {
                Text("AI Detail Enhancement (Core ML)")
            } footer: {
                Text("Optional, and not needed for colorizing (use the Colorize section for that). Load a Core ML image-to-image model, such as a Real-ESRGAN super-resolution model, to sharpen detail on device with the Neural Engine. To pick a .mlpackage, select it and click Open; don't open the folder.")
            }

            Section {
                Button("Reset All", systemImage: "arrow.counterclockwise") {
                    withAnimation { model.reset() }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $showingModelImporter,
                      allowedContentTypes: Self.modelTypes) { result in
            guard case .success(let url) = result else { return }
            let kind = importingModel
            Task {
                switch kind {
                case .colorizer: await model.loadColorizer(from: url)
                case .enhancer: await model.loadAIModel(from: url)
                }
            }
        }
    }

    @ViewBuilder
    private var colorizeSection: some View {
        @Bindable var model = model

        Section {
            if model.isMonochrome, model.colorizerName == nil {
                Label("This looks like a black-and-white photo. Load a colorization model to add color.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let name = model.colorizerName {
                Toggle(isOn: $model.settings.colorize) {
                    Label("Colorize Photo", systemImage: "paintbrush.pointed")
                }
                if model.settings.colorize {
                    AdjustmentSlider("Color Strength", systemImage: "drop",
                                     value: $model.settings.colorizeStrength)
                }
                if model.settings.colorize, !model.isMonochrome, model.previewOriginal != nil {
                    Label("This photo already has color. Colorizing replaces it.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                LabeledContent("Model", value: name)
                Button("Remove Colorization Model", role: .destructive) { model.removeColorizer() }
            } else {
                Button {
                    importingModel = .colorizer
                    showingModelImporter = true
                } label: {
                    Label("Load Colorization Model…", systemImage: "paintbrush.pointed")
                }
            }
        } header: {
            Text("Colorize")
        } footer: {
            Text("Adds natural color to black-and-white and sepia photos using an on-device Core ML colorization model. Only the color comes from the model, so the photo keeps all of its detail. Black-and-white photos are colorized automatically.")
        }
    }

    /// .mlpackage and .mlmodelc models are really folders. Unless the system
    /// knows them as packages, the picker would open them like a folder, so
    /// folders are selectable too: pick the .mlpackage itself.
    private static let modelTypes: [UTType] = [
        UTType(filenameExtension: "mlmodel"),
        UTType(filenameExtension: "mlpackage"),
        UTType(filenameExtension: "mlmodelc"),
        .package,
        .folder,
        .directory,
    ].compactMap { $0 }
}

struct AdjustmentSlider: View {
    let title: String
    let systemImage: String
    @Binding var value: Double
    var range: ClosedRange<Double>

    init(_ title: String, systemImage: String, value: Binding<Double>,
         range: ClosedRange<Double> = 0...1) {
        self.title = title
        self.systemImage = systemImage
        self._value = value
        self.range = range
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Text(value, format: .number.precision(.fractionLength(2)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
                .accessibilityLabel(title)
        }
    }
}
