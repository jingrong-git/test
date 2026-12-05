import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(RestorationModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var pickerItem: PhotosPickerItem?
    @State private var showingFileImporter = false
    @State private var exportDocument: JPEGDocument?
    @State private var showingExporter = false

    private var useSideBySide: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        true
        #endif
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("RenewMyOldPhoto")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbar }
                .fileExporter(isPresented: $showingExporter, document: exportDocument,
                              contentType: .jpeg, defaultFilename: "Restored Photo") { result in
                    if case .failure(let error) = result {
                        model.errorMessage = error.localizedDescription
                    }
                    exportDocument = nil
                }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await model.load(data: data)
                } else {
                    model.errorMessage = "That photo couldn't be loaded."
                }
                pickerItem = nil
            }
        }
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                Task { await model.load(fileURL: url) }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.load(fileURL: url) }
            return true
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .overlay(alignment: .bottom) { statusToast }
    }

    // MARK: - Layout

    @ViewBuilder
    private var content: some View {
        if let before = model.previewOriginal {
            let comparison = BeforeAfterView(before: before,
                                             after: model.previewRestored,
                                             isRendering: model.isRendering)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.secondary.opacity(0.08))

            if useSideBySide {
                HStack(spacing: 0) {
                    comparison
                    Divider()
                    ControlsView().frame(width: 340)
                }
            } else {
                VStack(spacing: 0) {
                    comparison.frame(maxHeight: 420)
                    Divider()
                    ControlsView()
                }
            }
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Bring an Old Photo Back to Life", systemImage: "photo.artframe")
        } description: {
            Text("Choose a scanned or photographed print. RenewMyOldPhoto removes dust and scratches, reduces grain, fixes faded and yellowed colors and sharpens detail, all on your device.")
        } actions: {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Open File…", systemImage: "folder") { showingFileImporter = true }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
                Button("Open File…", systemImage: "folder") { showingFileImporter = true }
            } label: {
                Label("Open", systemImage: "plus")
            }

            if model.original != nil {
                Menu {
                    Button("Save to Photos", systemImage: "square.and.arrow.down") {
                        Task { await model.saveToPhotos() }
                    }
                    Button("Export JPEG…", systemImage: "square.and.arrow.up") {
                        Task {
                            if let data = await model.renderFullResolution() {
                                exportDocument = JPEGDocument(data: data)
                                showingExporter = true
                            } else {
                                model.errorMessage = "The photo couldn't be rendered."
                            }
                        }
                    }
                } label: {
                    if model.isExporting {
                        ProgressView()
                    } else {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                }
                .disabled(model.isExporting)
            }
        }
    }

    // MARK: - Messages

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } })
    }

    @ViewBuilder
    private var statusToast: some View {
        if let message = model.statusMessage {
            Text(message)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(2.5))
                    withAnimation { model.statusMessage = nil }
                }
        }
    }
}

#Preview {
    ContentView()
        .environment(RestorationModel())
}
