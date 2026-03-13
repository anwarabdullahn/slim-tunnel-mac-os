import SwiftUI
import SlimCore

@main
struct SlimMenuBarApp: App {
    @StateObject private var viewModel = MenuBarViewModel()

    var body: some Scene {
        MenuBarExtra("Slim UI", systemImage: "point.3.filled.connected.trianglepath.dotted") {
            MenuBarContentView(viewModel: viewModel)
        }
    }
}
