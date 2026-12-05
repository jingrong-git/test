import SwiftUI
import UniformTypeIdentifiers

/// All restoration settings, grouped like the pipeline runs them.
struct ControlsView: View {
    @Environment(RestorationModel.self) private var model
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
                    .disabled(model.settings.colorMode != .keepColor)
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
                        showingModelImporter = true
                    } label: {
                        Label("Load AI Model…", systemImage: "brain")
                    }
                }
            } header: {
                Text("AI Enhancement (Core ML)")
            } footer: {
                Text("Optional. Load any Core ML image-to-image model, such as a Real-ESRGAN super-resolution model, to enhance detail on device with the Neural Engine. Everything runs on your device.")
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
            if case .success(let url) = result {
                Task { await model.loadAIModel(from: url) }
            }
        }
    }

    private static let modelTypes: [UTType] = [
        UTType(filenameExtension: "mlmodel"),
        UTType(filenameExtension: "mlpackage"),
        UTType(filenameExtension: "mlmodelc"),
        .package,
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
