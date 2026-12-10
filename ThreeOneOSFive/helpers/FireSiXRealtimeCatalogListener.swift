import Foundation

/// Receives a content-free catalog invalidation signal. The client then performs
/// its normal license + device-token authenticated sync; no package IDs or
/// license data are ever broadcast on this public channel.
@MainActor
final class FireSiXRealtimeCatalogListener {
    private let topic = "realtime:firesix:licensed-catalog"
    private let eventName = "catalog_changed"
    private var socket: URLSessionWebSocketTask?
    private var connectionTask: Task<Void, Never>?
    private var lastSignalAt: Date = .distantPast

    func start(onCatalogChanged: @escaping @MainActor () -> Void) {
        guard connectionTask == nil else { return }
        connectionTask = Task { [weak self] in
            guard let self else { return }
            await self.run(onCatalogChanged: onCatalogChanged)
        }
    }

    func stop() {
        connectionTask?.cancel()
        connectionTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func makeURL() -> URL? {
        guard var components = URLComponents(
            url: LicenseServiceConfiguration.functionsURL,
            resolvingAgainstBaseURL: false
        ) else { return nil }
        components.scheme = "wss"
        components.path = "/realtime/v1/websocket"
        components.queryItems = [
            URLQueryItem(name: "apikey", value: LicenseServiceConfiguration.publishableKey),
            URLQueryItem(name: "vsn", value: "1.0.0")
        ]
        return components.url
    }

    private func run(onCatalogChanged: @escaping @MainActor () -> Void) async {
        var retryDelay: UInt64 = 2
        while !Task.isCancelled {
            guard let url = makeURL() else { return }
            let task = URLSession.shared.webSocketTask(with: url)
            socket = task
            task.resume()

            do {
                try await sendJoin(on: task)
                retryDelay = 2
                let heartbeat = Task { [weak self, weak task] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                        guard !Task.isCancelled, let self, let task else { return }
                        try? await self.sendHeartbeat(on: task)
                    }
                }

                defer { heartbeat.cancel() }
                while !Task.isCancelled {
                    let message = try await task.receive()
                    guard case .string(let text) = message,
                          let data = text.data(using: .utf8),
                          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    else { continue }

                    if object["event"] as? String == "broadcast",
                       let payload = object["payload"] as? [String: Any],
                       payload["event"] as? String == eventName {
                        let now = Date()
                        guard now.timeIntervalSince(lastSignalAt) >= 2 else { continue }
                        lastSignalAt = now
                        onCatalogChanged()
                    }

                    if object["event"] as? String == "phx_close" ||
                       object["event"] as? String == "phx_error" {
                        break
                    }
                }
            } catch {
                // Network interruptions are expected; periodic sync remains the fallback.
            }

            task.cancel(with: .goingAway, reason: nil)
            if socket === task { socket = nil }
            guard !Task.isCancelled else { break }
            try? await Task.sleep(nanoseconds: retryDelay * 1_000_000_000)
            retryDelay = min(retryDelay * 2, 30)
        }
    }

    private func sendJoin(on task: URLSessionWebSocketTask) async throws {
        let message: [String: Any] = [
            "topic": topic,
            "event": "phx_join",
            "payload": [
                "config": [
                    "broadcast": ["ack": false, "self": false],
                    "presence": ["enabled": false],
                    "postgres_changes": [],
                    "private": false
                ]
            ],
            "ref": "1",
            "join_ref": "1"
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }

    private func sendHeartbeat(on task: URLSessionWebSocketTask) async throws {
        let message: [String: Any] = [
            "topic": "phoenix",
            "event": "heartbeat",
            "payload": [:],
            "ref": UUID().uuidString,
            "join_ref": NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }
}
