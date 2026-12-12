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
                let joinRef = UUID().uuidString
                try await sendJoin(on: task, joinRef: joinRef)
                try await waitForJoinConfirmation(on: task, joinRef: joinRef)
                print("[FireSiX Realtime] Canal inscrito: \(topic)")
                retryDelay = 2
                let heartbeat = Task { [weak self, weak task] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                        guard !Task.isCancelled, let self, let task else { return }
                        do {
                            try await self.sendHeartbeat(on: task)
                        } catch {
                            print("[FireSiX Realtime] Heartbeat falhou: \\(error.localizedDescription)")
                            task.cancel(with: .goingAway, reason: nil)
                            return
                        }
                    }
                }

                defer { heartbeat.cancel() }
                while !Task.isCancelled {
                    let message = try await task.receive()
                    guard case .string(let text) = message,
                          let data = text.data(using: .utf8),
                          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    else { continue }

                    if Self.isCatalogBroadcast(object, eventName: eventName) {
                        print("[FireSiX Realtime] Evento de catálogo recebido.")
                        let now = Date()
                        guard now.timeIntervalSince(lastSignalAt) >= 2 else { continue }
                        lastSignalAt = now
                        onCatalogChanged()
                    }

                    if object["event"] as? String == "phx_close" ||
                       object["event"] as? String == "phx_error" {
                        let reason = Self.serverReason(from: object)
                        throw RealtimeListenerError.serverRejected(reason)
                    }
                }
            } catch {
                print("[FireSiX Realtime] Conexão encerrada: \(error.localizedDescription)")
                // Network interruptions are expected; periodic sync remains the fallback.
            }

            task.cancel(with: .goingAway, reason: nil)
            if socket === task { socket = nil }
            guard !Task.isCancelled else { break }
            try? await Task.sleep(nanoseconds: retryDelay * 1_000_000_000)
            retryDelay = min(retryDelay * 2, 30)
        }
    }

    private static func isCatalogBroadcast(_ object: [String: Any], eventName: String) -> Bool {
        guard object["event"] as? String == "broadcast",
              let payload = object["payload"] as? [String: Any] else {
            return false
        }

        if payload["event"] as? String == eventName {
            return true
        }

        // Accept the nested envelope as well, without trusting any package data
        // from the public broadcast. The authenticated catalog endpoint remains
        // the only source of package IDs and revocation reasons.
        if let nestedPayload = payload["payload"] as? [String: Any],
           nestedPayload["event"] as? String == eventName {
            return true
        }

        return false
    }

    private func sendJoin(on task: URLSessionWebSocketTask, joinRef: String) async throws {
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
            "ref": joinRef,
            "join_ref": joinRef
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }


    /// Does not treat a successful WebSocket handshake as a successful channel
    /// subscription. Waits for the matching Phoenix phx_reply and validates its
    /// status before the listener starts heartbeats or processes broadcasts.
    private func waitForJoinConfirmation(
        on task: URLSessionWebSocketTask,
        joinRef: String
    ) async throws {
        while !Task.isCancelled {
            let message = try await task.receive()
            guard case .string(let text) = message,
                  let data = text.data(using: .utf8),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            let event = object["event"] as? String
            if event == "phx_reply", object["ref"] as? String == joinRef {
                let payload = object["payload"] as? [String: Any] ?? [:]
                let status = payload["status"] as? String
                guard status == "ok" else {
                    throw RealtimeListenerError.joinRejected(Self.serverReason(from: payload))
                }
                return
            }

            if event == "phx_error" || event == "phx_close" {
                throw RealtimeListenerError.serverRejected(Self.serverReason(from: object))
            }
        }
        throw CancellationError()
    }

    private static func serverReason(from object: [String: Any]) -> String {
        let payload = object["payload"] as? [String: Any] ?? object
        if let response = payload["response"] as? [String: Any],
           let message = response["message"] as? String {
            return message
        }
        if let message = payload["message"] as? String { return message }
        if let reason = payload["reason"] as? String { return reason }
        if let status = payload["status"] as? String { return "status=\(status)" }
        return "resposta sem detalhe do servidor"
    }

    private enum RealtimeListenerError: LocalizedError {
        case joinRejected(String)
        case serverRejected(String)

        var errorDescription: String? {
            switch self {
            case .joinRejected(let reason):
                return "Inscrição no canal rejeitada: \(reason)"
            case .serverRejected(let reason):
                return "Servidor encerrou/rejeitou o canal: \(reason)"
            }
        }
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
