import SwiftUI
import AppKit
import Foundation
import ServiceManagement
import SlimCore

struct MenuBarContentView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var loginPromptTunnel: TunnelState?
    @State private var promptedLoginTunnelIDs: Set<UUID> = []
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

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

            Menu {
                if let user = viewModel.slimUser {
                    Text(user)
                    Button {
                        Task { await viewModel.slimLogout() }
                    } label: {
                        Label("Logout", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    Button {
                        runSlimLoginInTerminal()
                        Task { await viewModel.refreshSlimAuth() }
                    } label: {
                        Label("Slim Login", systemImage: "person.badge.key")
                    }
                }

                Divider()

                Toggle(isOn: launchAtLoginBinding) {
                    Label {
                        Text("Launch at Login")
                    } icon: {
                        Image(systemName: "power.circle.fill")
                            .foregroundColor(launchAtLogin ? .green : .secondary)
                    }
                }
            } label: {
                Label("Settings", systemImage: "gear")
            }

            Button {
                Task { await viewModel.refreshContainers() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }

            Button {
                Task {
                    await viewModel.shutdown()
                    NSApplication.shared.terminate(nil)
                }
            } label: {
                Label("Quit", systemImage: "power")
            }
        }
        .task {
            await viewModel.loadIfNeeded()
            evaluateLoginPrompt(from: viewModel.tunnels)
            await viewModel.refreshSlimAuth()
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

            ForEach(containerGroups()) { group in
                Menu {
                    ForEach(group.services) { service in
                        Menu {
                            if service.container.ports.isEmpty {
                                Text("No published ports")
                                    .foregroundStyle(.secondary)
                            } else {
                                let serviceTunnels = tunnels(for: service.container)
                                ForEach(service.container.ports) { port in
                                    let busy = hasTunnel(for: port, in: serviceTunnels)
                                    Button(portActionTitle(for: port)) {
                                        viewModel.expose(container: service.container, port: port)
                                    }
                                    .disabled(busy)
                                }
                            }
                        } label: {
                            Label(service.serviceName, systemImage: "shippingbox")
                        }
                    }
                } label: {
                    Label(group.name, systemImage: "square.stack.3d.up")
                }
            }
        }

        Section("Active Tunnels") {
            if viewModel.tunnels.isEmpty {
                Text("No active tunnels")
                    .foregroundStyle(.secondary)
            }

            ForEach(viewModel.tunnels.sorted(by: tunnelSort(lhs:rhs:))) { tunnel in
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

                    if tunnel.status == .failed {
                        Button("Retry Tunnel") {
                            viewModel.retryTunnel(id: tunnel.id)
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

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    // non-fatal: user may have denied the request
                }
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        )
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
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "\(NSHomeDirectory())/.slim/bin:/opt/homebrew/bin:/usr/local/bin"
        env["PATH"] = "\(extraPaths):\(env["PATH"] ?? "/usr/bin:/bin")"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "slim login"]
        process.environment = env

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

    private func tunnelSort(lhs: TunnelState, rhs: TunnelState) -> Bool {
        if lhs.containerName == rhs.containerName {
            return lhs.hostPort < rhs.hostPort
        }
        return lhs.containerName.localizedCaseInsensitiveCompare(rhs.containerName) == .orderedAscending
    }

    private func containerGroups() -> [ContainerGroup] {
        let serviceItems = viewModel.containers.map { container -> ContainerService in
            ContainerService(container: container, serviceName: displayServiceName(for: container))
        }

        let grouped = Dictionary(grouping: serviceItems, by: { displayGroupName(for: $0.container) })

        return grouped
            .map { key, services in
                ContainerGroup(
                    name: key,
                    services: services.sorted {
                        $0.serviceName.localizedCaseInsensitiveCompare($1.serviceName) == .orderedAscending
                    }
                )
            }
            .sorted { lhs, rhs in
                lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    private func displayGroupName(for container: RunningContainer) -> String {
        if let composeProject = container.composeProject?.trimmingCharacters(in: .whitespacesAndNewlines), !composeProject.isEmpty {
            return composeProject
        }

        return fallbackGrouping(name: container.name).group
    }

    private func displayServiceName(for container: RunningContainer) -> String {
        if let composeService = container.composeService?.trimmingCharacters(in: .whitespacesAndNewlines), !composeService.isEmpty {
            return composeService
        }

        return fallbackGrouping(name: container.name).service
    }

    private func fallbackGrouping(name: String) -> (group: String, service: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ("Unknown", "Unknown")
        }

        let parts = trimmed.split(separator: "-").map(String.init)
        if parts.count >= 3, let last = parts.last, Int(last) != nil {
            let service = parts[parts.count - 2]
            let groupParts = parts.dropLast(2)
            let group = groupParts.joined(separator: "-")
            if !group.isEmpty {
                return (group, service)
            }
        }

        return (trimmed, trimmed)
    }

    private func portActionTitle(for port: ContainerPort) -> String {
        if port.hostPort == port.containerPort {
            return "Expose \(port.hostPort)/\(port.protocolType.rawValue)"
        }

        return "Expose \(port.hostPort) -> \(port.containerPort)/\(port.protocolType.rawValue)"
    }

    private func tunnelStatusLabel(_ tunnel: TunnelState) -> some View {
        Text(tunnelStatusAttributedString(tunnel))
    }

    private func tunnelStatusAttributedString(_ tunnel: TunnelState) -> AttributedString {
        var dot = AttributedString(tunnelStatusDot(tunnel.status) + " ")
        dot.font = .system(size: 8)

        let name = AttributedString("\(tunnelDisplayName(tunnel)):\(tunnel.hostPort) - \(tunnel.status.label)")

        return dot + name
    }

    private func tunnelStatusDot(_ status: TunnelStatus) -> String {
        switch status {
        case .active:
            return "🟢"
        case .starting, .stopping:
            return "🟡"
        case .failed:
            return "🔴"
        }
    }

    private func tunnelDisplayName(_ tunnel: TunnelState) -> String {
        if let container = viewModel.containers.first(where: { $0.id == tunnel.containerId }) {
            return displayServiceName(for: container)
        }

        return fallbackGrouping(name: tunnel.containerName).service
    }
}

private struct ContainerGroup: Identifiable {
    let name: String
    let services: [ContainerService]

    var id: String { name }
}

private struct ContainerService: Identifiable {
    let container: RunningContainer
    let serviceName: String

    var id: String { container.id }
}
