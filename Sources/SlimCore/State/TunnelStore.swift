import Foundation
import Combine

@MainActor
public final class TunnelStore: ObservableObject {
    @Published public private(set) var tunnels: [TunnelState] = []

    public init() {}

    public func upsert(_ tunnel: TunnelState) {
        if let index = tunnels.firstIndex(where: { $0.id == tunnel.id }) {
            tunnels[index] = tunnel
        } else {
            tunnels.append(tunnel)
        }
    }

    public func remove(id: UUID) {
        tunnels.removeAll(where: { $0.id == id })
    }

    public func update(id: UUID, mutate: (inout TunnelState) -> Void) {
        guard let index = tunnels.firstIndex(where: { $0.id == id }) else {
            return
        }
        mutate(&tunnels[index])
    }

    public func clear() {
        tunnels.removeAll()
    }
}
