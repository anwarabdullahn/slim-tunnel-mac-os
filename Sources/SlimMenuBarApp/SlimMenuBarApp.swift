import SwiftUI
import AppKit
import SlimCore

@main
struct SlimMenuBarApp: App {
    @StateObject private var viewModel = MenuBarViewModel()
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appLifecycleDelegate

    init() {
        appLifecycleDelegate.shutdownHandler = viewModel
    }

    var body: some Scene {
        MenuBarExtra("Slim UI", systemImage: "point.3.filled.connected.trianglepath.dotted") {
            MenuBarContentView(viewModel: viewModel)
        }
    }
}

@MainActor
private protocol AppShutdownHandling: AnyObject {
    func shutdown() async
}

extension MenuBarViewModel: AppShutdownHandling {}

@MainActor
private final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    weak var shutdownHandler: AppShutdownHandling?
    private var terminationInProgress = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationInProgress else {
            return .terminateNow
        }

        guard let shutdownHandler else {
            return .terminateNow
        }

        terminationInProgress = true

        Task { @MainActor in
            await shutdownHandler.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }

        return .terminateLater
    }
}
