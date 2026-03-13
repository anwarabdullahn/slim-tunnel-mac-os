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
                let containerTunnels = tunnels(for: container)

                Menu(containerMenuTitle(container: container, tunnels: containerTunnels)) {
                    if container.ports.isEmpty {
                        Text("No published ports")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(container.ports) { port in
                            let busy = hasTunnel(for: port, in: containerTunnels)
                            Button(portActionTitle(for: port)) {
                                viewModel.expose(container: container, port: port)
                            }
                            .disabled(busy)
                        }
                    }

                    Divider()

                    if containerTunnels.isEmpty {
                        Text("No tunnels")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(containerTunnels) { tunnel in
                        Menu {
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
                        } label: {
                            tunnelStatusLabel(tunnel)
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

    private func tunnels(for container: RunningContainer) -> [TunnelState] {
        viewModel.tunnels
            .filter { $0.containerId == container.id }
            .sorted { lhs, rhs in lhs.hostPort < rhs.hostPort }
    }

    private func hasTunnel(for port: ContainerPort, in tunnels: [TunnelState]) -> Bool {
        tunnels.contains(where: { tunnel in
            tunnel.hostPort == port.hostPort && tunnel.status != .failed
        })
    }

    private func containerMenuTitle(container: RunningContainer, tunnels: [TunnelState]) -> String {
        if tunnels.isEmpty {
            return "\(container.name) - \(container.image)"
        }

        return "\(container.name) - \(container.image) (\(tunnels.count) tunnel\(tunnels.count == 1 ? "" : "s"))"
    }

    private func portActionTitle(for port: ContainerPort) -> String {
        if port.hostPort == port.containerPort {
            return "Expose \(port.hostPort)/\(port.protocolType.rawValue)"
        }

        return "Expose \(port.hostPort) -> \(port.containerPort)/\(port.protocolType.rawValue)"
    }

    private func tunnelStatusLabel(_ tunnel: TunnelState) -> some View {
        Label {
            Text("\(tunnel.hostPort) - \(tunnel.status.label)")
        } icon: {
            Image(systemName: "circle.fill")
                .foregroundStyle(tunnelStatusColor(tunnel.status))
        }
    }

    private func tunnelStatusColor(_ status: TunnelStatus) -> Color {
        switch status {
        case .active:
            return .green
        case .starting, .stopping:
            return .yellow
        case .failed:
            return .red
        }
    }
}
