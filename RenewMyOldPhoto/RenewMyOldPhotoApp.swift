import SwiftUI

@main
struct RenewMyOldPhotoApp: App {
    @State private var model = RestorationModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
        }
        #if os(macOS)
        .defaultSize(width: 1200, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
        #endif
    }
}
