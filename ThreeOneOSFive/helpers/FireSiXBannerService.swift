import Foundation
import SwiftUI
import UIKit

struct FireSiXBanner: Decodable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let alt_text: String?
    let display_order: Int
    let image_url: URL

    enum CodingKeys: String, CodingKey {
        case id, title, alt_text, display_order, image_url
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        alt_text = try values.decodeIfPresent(String.self, forKey: .alt_text)
        display_order = try values.decode(Int.self, forKey: .display_order)
        let rawURL = try values.decode(URL.self, forKey: .image_url)
        guard rawURL.scheme == "https",
              rawURL.host == "tiaogsfbvxyzfpkvchhs.supabase.co" else {
            throw DecodingError.dataCorruptedError(
                forKey: .image_url,
                in: values,
                debugDescription: "Banner image URL is not an approved HTTPS URL."
            )
        }
        image_url = rawURL
    }
}

private struct FireSiXBannerResponse: Decodable {
    let banners: [FireSiXBanner]
}

@MainActor
final class FireSiXBannerStore: ObservableObject {
    @Published private(set) var banners: [FireSiXBanner] = []
    @Published private(set) var isRefreshing = false

    private let endpoint = LicenseServiceConfiguration.functionsURL
        .appendingPathComponent("list-firesix-banners")
    private let cacheURL: URL
    private let realtime = FireSiXBannerRealtimeListener()
    private var refreshTask: Task<Void, Never>?

    init() {
        let cacheDirectory = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("FireSiXBannerCache", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: cacheDirectory,
            withIntermediateDirectories: true
        )
        cacheURL = cacheDirectory.appendingPathComponent("banners.json")
        loadCachedBanners()
        startRealtime()
        refresh()
    }

    deinit {
        refreshTask?.cancel()
    }

    func startRealtime() {
        realtime.start { [weak self] in
            self?.refresh()
        }
    }

    func stopRealtime() {
        realtime.stop()
    }

    private func reportDiagnostic(_ stage: String, _ detail: String = "") {
        guard let url = URL(string: "https://tiaogsfbvxyzfpkvchhs.supabase.co/functions/v1/report-firesix-banner-diagnostic") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(LicenseServiceConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        let payload: [String: String] = ["stage": stage, "detail": String(detail.prefix(240)), "app": "FireSiX/8"]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        request.httpBody = body
        URLSession.shared.dataTask(with: request).resume()
    }

    func refresh() {
        guard refreshTask == nil else { return }
        reportDiagnostic("catalog_request_started")
        isRefreshing = true
        refreshTask = Task { [weak self] in
            defer {
                self?.isRefreshing = false
                self?.refreshTask = nil
            }
            guard let self else { return }
            do {
                var request = URLRequest(url: endpoint)
                request.httpMethod = "GET"
                request.timeoutInterval = 20
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue(
                    LicenseServiceConfiguration.publishableKey,
                    forHTTPHeaderField: "apikey"
                )
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    log("banners: catalog response is not HTTP; received \(type(of: response))")
                    reportDiagnostic("catalog_non_http_response")
                    return
                }
                reportDiagnostic("catalog_http_response", "status=\(http.statusCode); bytes=\(data.count)")
                guard http.statusCode == 200 else {
                    let body = String(data: data.prefix(300), encoding: .utf8)?
                        .replacingOccurrences(of: "\n", with: " ") ?? "<non-text body>"
                    log("banners: catalog HTTP \(http.statusCode); body preview: \(body)")
                    return
                }
                let decoded: FireSiXBannerResponse
                do {
                    decoded = try JSONDecoder().decode(FireSiXBannerResponse.self, from: data)
                } catch {
                    log("banners: catalog JSON decode failed; bytes=\(data.count); \(Self.describeDecodingError(error))")
                    reportDiagnostic("catalog_decode_failed", Self.describeDecodingError(error))
                    throw error
                }
                guard !Task.isCancelled else { return }
                log("banners: catalog loaded successfully; count=\(decoded.banners.count); bytes=\(data.count)")
                reportDiagnostic("catalog_decoded", "count=\(decoded.banners.count); bytes=\(data.count)")
                let ordered = decoded.banners.sorted {
                    if $0.display_order != $1.display_order {
                        return $0.display_order < $1.display_order
                    }
                    return $0.id.uuidString < $1.id.uuidString
                }
                self.banners = ordered
                try? data.write(to: self.cacheURL, options: .atomic)
                self.pruneImageCache(keeping: Set(ordered.map { $0.id.uuidString + ".image" }))
            } catch {
                // Keep the last known-good local catalog when offline or unavailable.
                log("banners: refresh failed; keeping last known-good catalog; error=\(error.localizedDescription)")
                reportDiagnostic("catalog_request_failed", error.localizedDescription)
            }
        }
    }

    private static func describeDecodingError(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return error.localizedDescription
        }
        switch decodingError {
        case .keyNotFound(let key, let context):
            return "missing key=\(key.stringValue); path=\(context.codingPath.map(\.stringValue).joined(separator: ".")); detail=\(context.debugDescription)"
        case .typeMismatch(let type, let context):
            return "type mismatch expected=\(type); path=\(context.codingPath.map(\.stringValue).joined(separator: ".")); detail=\(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "missing value expected=\(type); path=\(context.codingPath.map(\.stringValue).joined(separator: ".")); detail=\(context.debugDescription)"
        case .dataCorrupted(let context):
            return "corrupt data; path=\(context.codingPath.map(\.stringValue).joined(separator: ".")); detail=\(context.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }

    private func pruneImageCache(keeping filenames: Set<String>) {
        let directory = cacheURL.deletingLastPathComponent()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }
        for file in files where file.pathExtension == "image" {
            if !filenames.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func loadCachedBanners() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cached = try? JSONDecoder().decode(FireSiXBannerResponse.self, from: data) else {
            return
        }
        banners = cached.banners.sorted {
            if $0.display_order != $1.display_order {
                return $0.display_order < $1.display_order
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

@MainActor
private final class FireSiXBannerRealtimeListener {
    private let topic = "firesix:banners"
    private let eventName = "banner_catalog_changed"
    private var socket: URLSessionWebSocketTask?
    private var connectionTask: Task<Void, Never>?

    func start(onChanged: @escaping @MainActor () -> Void) {
        guard connectionTask == nil else { return }
        connectionTask = Task { [weak self] in
            guard let self else { return }
            await self.run(onChanged: onChanged)
        }
    }

    func stop() {
        connectionTask?.cancel()
        connectionTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func run(onChanged: @escaping @MainActor () -> Void) async {
        var retryDelay: UInt64 = 2
        while !Task.isCancelled {
            guard var components = URLComponents(
                url: LicenseServiceConfiguration.functionsURL,
                resolvingAgainstBaseURL: false
            ) else { return }
            components.scheme = "wss"
            components.path = "/realtime/v1/websocket"
            components.queryItems = [
                URLQueryItem(name: "apikey", value: LicenseServiceConfiguration.publishableKey),
                URLQueryItem(name: "vsn", value: "1.0.0")
            ]
            guard let url = components.url else { return }
            let task = URLSession.shared.webSocketTask(with: url)
            socket = task
            task.resume()

            do {
                let joinRef = UUID().uuidString
                try await sendJoin(on: task, ref: joinRef)
                try await waitForJoin(on: task, ref: joinRef)
                log("banners: Realtime channel subscribed; topic=\(topic)")
                retryDelay = 2
                let heartbeat = Task { [weak task] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 20_000_000_000)
                        guard !Task.isCancelled, let task else { return }
                        do {
                            try await Self.sendHeartbeat(on: task)
                        } catch {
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
                          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }
                    if Self.isBannerEvent(object, eventName: eventName) {
                        log("banners: Realtime invalidation event received")
                        onChanged()
                    }
                    if let event = object["event"] as? String,
                       event == "phx_error" || event == "phx_close" {
                        throw URLError(.networkConnectionLost)
                    }
                }
            } catch {
                log("banners: Realtime connection ended; error=\(error.localizedDescription)")
                // Reconnect with bounded backoff. Cached banners remain visible.
            }

            task.cancel(with: .goingAway, reason: nil)
            if socket === task { socket = nil }
            guard !Task.isCancelled else { break }
            try? await Task.sleep(nanoseconds: retryDelay * 1_000_000_000)
            retryDelay = min(retryDelay * 2, 30)
        }
    }

    private func sendJoin(on task: URLSessionWebSocketTask, ref: String) async throws {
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
            "ref": ref,
            "join_ref": ref
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private func waitForJoin(on task: URLSessionWebSocketTask, ref: String) async throws {
        while !Task.isCancelled {
            let message = try await task.receive()
            guard case .string(let text) = message,
                  let data = text.data(using: .utf8),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if object["event"] as? String == "phx_reply",
               object["ref"] as? String == ref {
                let payload = object["payload"] as? [String: Any] ?? [:]
                guard payload["status"] as? String == "ok" else {
                    let reason = (payload["response"] as? [String: Any])?["message"] as? String
                        ?? payload["status"] as? String
                        ?? "unknown rejection"
                    log("banners: Realtime subscription rejected; reason=\(reason)")
                    throw URLError(.cannotConnectToHost)
                }
                return
            }
            if let event = object["event"] as? String,
               event == "phx_error" || event == "phx_close" {
                throw URLError(.cannotConnectToHost)
            }
        }
        throw CancellationError()
    }

    private static func isBannerEvent(_ object: [String: Any], eventName: String) -> Bool {
        guard object["event"] as? String == "broadcast",
              let payload = object["payload"] as? [String: Any] else { return false }
        if payload["event"] as? String == eventName { return true }
        return (payload["payload"] as? [String: Any])?["event"] as? String == eventName
    }

    private static func sendHeartbeat(on task: URLSessionWebSocketTask) async throws {
        let message: [String: Any] = [
            "topic": "phoenix",
            "event": "heartbeat",
            "payload": [:],
            "ref": UUID().uuidString,
            "join_ref": NSNull()
        ]
        let data = try JSONSerialization.data(withJSONObject: message)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }
}

struct FireSiXBannerCarousel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var bannerStore: FireSiXBannerStore
    @State private var selectedIndex = 0

    var body: some View {
        VStack(spacing: 9) {
            if bannerStore.banners.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
                    .aspectRatio(3.2, contentMode: .fit)
                    .overlay {
                        ProgressView()
                            .tint(AppTheme.accent)
                    }
                    .accessibilityLabel("Banner loading")
            } else {
                TabView(selection: $selectedIndex) {
                    ForEach(Array(bannerStore.banners.enumerated()), id: \.element.id) { index, banner in
                        FireSiXBannerCard(banner: banner)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .aspectRatio(3.2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if bannerStore.banners.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(bannerStore.banners.indices, id: \.self) { index in
                            Capsule()
                                .fill(index == selectedIndex ? AppTheme.accent : Color.secondary.opacity(0.28))
                                .frame(width: index == selectedIndex ? 18 : 6, height: 6)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        .task(id: bannerStore.banners.map(\.id)) {
            selectedIndex = 0
            guard bannerStore.banners.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                let next = (selectedIndex + 1) % bannerStore.banners.count
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                    selectedIndex = next
                }
            }
        }
    }
}

private struct FireSiXBannerCard: View {
    @StateObject private var imageLoader = FireSiXBannerImageLoader()
    let banner: FireSiXBanner

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color(uiColor: .secondarySystemBackground))
            if let image = imageLoader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white)
            }
            LinearGradient(
                colors: [.clear, .black.opacity(0.52)],
                startPoint: .center,
                endPoint: .bottom
            )
            if !banner.title.isEmpty {
                Text(banner.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(14)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(banner.alt_text?.isEmpty == false ? banner.alt_text! : banner.title)
        .task(id: banner.image_url) {
            await imageLoader.load(url: banner.image_url, id: banner.id)
        }
    }
}

private func reportBannerDiagnostic(_ stage: String, _ detail: String = "") {
    guard let url = URL(string: "https://tiaogsfbvxyzfpkvchhs.supabase.co/functions/v1/report-firesix-banner-diagnostic") else { return }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 8
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(LicenseServiceConfiguration.publishableKey, forHTTPHeaderField: "apikey")
    let payload: [String: String] = ["stage": stage, "detail": String(detail.prefix(240)), "app": "FireSiX/8"]
    guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
    request.httpBody = body
    URLSession.shared.dataTask(with: request).resume()
}

@MainActor
private final class FireSiXBannerImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    private var activeURL: URL?

    func load(url: URL, id: UUID) async {
        guard activeURL != url else { return }
        activeURL = url
        let directory = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("FireSiXBannerCache", isDirectory: true)
        let fileURL = directory.appendingPathComponent(id.uuidString + ".image")
        if let data = try? Data(contentsOf: fileURL),
           let cached = UIImage(data: data) {
            image = cached
            log("banners: image cache hit; id=\(id.uuidString)")
        }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            request.timeoutInterval = 25
            log("banners: image request started; id=\(id.uuidString)")
            reportBannerDiagnostic("image_request_started", "id=\(id.uuidString)")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                log("banners: image response is not HTTP; id=\(id.uuidString)")
                reportBannerDiagnostic("image_non_http_response", "id=\(id.uuidString)")
                return
            }
            reportBannerDiagnostic("image_http_response", "id=\(id.uuidString); status=\(http.statusCode); bytes=\(data.count)")
            guard (200..<300).contains(http.statusCode) else {
                log("banners: image HTTP \(http.statusCode); id=\(id.uuidString); bytes=\(data.count)")
                return
            }
            guard let downloaded = UIImage(data: data) else {
                log("banners: image decode failed; id=\(id.uuidString); bytes=\(data.count)")
                reportBannerDiagnostic("image_decode_failed", "id=\(id.uuidString); bytes=\(data.count)")
                return
            }
            guard activeURL == url else {
                log("banners: image result ignored because URL changed; id=\(id.uuidString)")
                return
            }
            image = downloaded
            try? data.write(to: fileURL, options: .atomic)
            log("banners: image downloaded and cached; id=\(id.uuidString); bytes=\(data.count)")
            reportBannerDiagnostic("image_loaded", "id=\(id.uuidString); bytes=\(data.count)")
        } catch {
            log("banners: image download failed; id=\(id.uuidString); error=\(error.localizedDescription)")
            reportBannerDiagnostic("image_download_failed", "id=\(id.uuidString); error=\(error.localizedDescription)")
            // Keep the cached image if the network is unavailable.
        }
    }
}
