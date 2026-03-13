import SwiftUI
import AppKit
import Foundation
import SlimCore

struct MenuBarContentView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var loginPromptTunnel: TunnelState?
    @State private var promptedLoginTunnelIDs: Set<UUID> = []

    var body: some View {
        Group {
            switch viewModel.bootstrapState {
            case .idle:
                statusRow(label: "Loading...")

            case .loading(let message):
                statusRow(label: message)

            case .installing(let message):
                statusRow(label: message)

            case .error(let message):
                Text(message)
                    .font(.caption)
                Button("Retry") {
                    Task { await viewModel.load() }
                }

            case .ready:
                readyContent
            }

            Divider()

            Button("Refresh") {
                Task { await viewModel.refreshContainers() }
            }

            Button("Quit") {
                Task {
                    await viewModel.shutdown()
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .task {
            await viewModel.loadIfNeeded()
            evaluateLoginPrompt(from: viewModel.tunnels)
        }
        .onChange(of: viewModel.tunnels) { tunnels in
            evaluateLoginPrompt(from: tunnels)
        }
        .alert(
            "Slim Login Required",
            isPresented: Binding(
                get: { loginPromptTunnel != nil },
                set: { isPresented in
                    if !isPresented {
                        loginPromptTunnel = nil
                    }
                }
            ),
            actions: {
                Button("Run Login Again") {
                    runSlimLoginInTerminal()
                    loginPromptTunnel = nil
                }
                Button("Not Now", role: .cancel) {
                    loginPromptTunnel = nil
                }
            },
            message: {
                if let tunnel = loginPromptTunnel {
                    Text("\(tunnel.containerName):\(tunnel.hostPort) needs Slim authentication. Login has been opened automatically in Terminal; finish once and this tunnel will retry automatically.")
                }
            }
        )
    }

    @ViewBuilder
    private var readyContent: some View {
        Section("Running Containers") {
            if viewModel.containers.isEmpty {
                Text("No running containers")
                    .foregroundStyle(.secondary)
            }

            ForEach(viewModel.containers) { container in
                Menu("\(container.name) - \(container.image)") {
                    if container.ports.isEmpty {
                        Text("No published ports")
                    }

                    ForEach(container.ports) { port in
                        Button("Expose \(port.hostPort) -> \(port.containerPort)/\(port.protocolType.rawValue)") {
                            viewModel.expose(container: container, port: port)
                        }
                    }
                }
            }
        }

        Section("Active Tunnels") {
            if viewModel.tunnels.isEmpty {
                Text("No active tunnels")
                    .foregroundStyle(.secondary)
            }

            ForEach(viewModel.tunnels) { tunnel in
                Menu("\(tunnel.containerName):\(tunnel.hostPort) - \(tunnel.status.label)") {
                    if let url = tunnel.publicURL {
                        Button("Copy URL") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }

                        Button("Open in Browser") {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    Button("Stop Tunnel") {
                        viewModel.stopTunnel(id: tunnel.id)
                    }
                    .disabled(tunnel.status == .stopping)

                    if let errorMessage = tunnel.errorMessage {
                        Divider()
                        Text(errorMessage)
                            .foregroundStyle(.red)

                        if errorMessage.lowercased().contains("slim login") {
                            Button("Run slim login in Terminal") {
                                runSlimLoginInTerminal()
                            }
                        }
                    }
                }
            }
        }
    }

    private func statusRow(label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(label)
                .font(.caption)
        }
    }

    private func runSlimLoginInTerminal() {
        let script = "tell application \"Terminal\" to do script \"slim login\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        do {
            try process.run()
        } catch {
            NSSound.beep()
        }
    }

    private func evaluateLoginPrompt(from tunnels: [TunnelState]) {
        guard loginPromptTunnel == nil else {
            return
        }

        guard let tunnel = tunnels.first(where: { tunnel in
            guard !promptedLoginTunnelIDs.contains(tunnel.id) else {
                return false
            }
            guard let errorMessage = tunnel.errorMessage else {
                return false
            }
            return errorMessage.localizedCaseInsensitiveContains("slim login")
        }) else {
            return
        }

        promptedLoginTunnelIDs.insert(tunnel.id)
        runSlimLoginInTerminal()
        loginPromptTunnel = tunnel
    }
}
