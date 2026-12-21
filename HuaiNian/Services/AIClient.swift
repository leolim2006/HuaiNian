import UIKit

/// Where the HuaiNian AI Server runs (Leo's laptop) and the code that unlocks it.
struct AIServerConfig: Codable, Equatable {
    /// Address on the same Wi-Fi, e.g. http://192.168.1.20:8765
    var lan: String
    /// Optional internet address (Tailscale Funnel), e.g. https://laptop.tailnet.ts.net
    var web: String?
    var token: String

    private static let key = "aiServerConfig"

    static var saved: AIServerConfig? {
        get {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(AIServerConfig.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    /// Reads the QR code shown by the server's pairing page.
    static func parse(qr text: String) -> AIServerConfig? {
        struct Payload: Decodable {
            let huainian: Int
            let lan: String
            let web: String?
            let token: String
        }
        guard let data = text.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.huainian >= 1 else { return nil }
        return AIServerConfig(lan: payload.lan, web: payload.web, token: payload.token)
    }

    /// Builds a config from a typed address ("192.168.1.20", "192.168.1.20:8765" or a full URL).
    static func manual(address: String, token: String) -> AIServerConfig? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !code.isEmpty else { return nil }
        if !text.contains("://") {
            if !text.contains(":") { text += ":8765" }
            text = "http://" + text
        }
        guard URL(string: text) != nil else { return nil }
        if text.hasPrefix("https://") {
            return AIServerConfig(lan: text, web: text, token: code)
        }
        return AIServerConfig(lan: text, web: nil, token: code)
    }

    var addresses: [URL] {
        [lan, web].compactMap { $0 }.compactMap { URL(string: $0) }
    }
}

struct AIHealth: Decodable {
    let name: String
    let version: String
    let ready: Bool
    let engine: String
    let isAI: Bool
    let gpu: String
    let queue: Int
}

struct AIJob: Decodable {
    let id: String
    let status: String
    let progress: Double
    let message: String
    let position: Int
    let width: Int
    let height: Int

    var isFinished: Bool { status == "done" || status == "failed" }
}

enum AIError: LocalizedError {
    case notPaired
    case unreachable
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notPaired:
            return "Pair this phone with the HuaiNian AI Server first."
        case .unreachable:
            return "Can't reach the AI server. Check that the laptop is on and the server is running. Away from home, internet sharing must be turned on in the tray menu."
        case .server(let message):
            return message
        }
    }
}

/// FastAPI error body: {"detail": "..."}
private struct ServerErrorDetail: Decodable {
    let detail: String
}

/// Talks to the HuaiNian AI Server over HTTP.
final class AIClient {
    let config: AIServerConfig
    private var baseURL: URL?
    private let session: URLSession

    init(config: AIServerConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    static func paired() throws -> AIClient {
        guard let config = AIServerConfig.saved else { throw AIError.notPaired }
        return AIClient(config: config)
    }

    /// Tries the Wi-Fi address first, then the internet address, and remembers whichever answers.
    @discardableResult
    func connect() async throws -> AIHealth {
        var lastError: Error = AIError.unreachable
        for (index, base) in config.addresses.enumerated() {
            var request = URLRequest(url: base.appendingPathComponent("health"))
            request.timeoutInterval = index == 0 && config.addresses.count > 1 ? 4 : 10
            authorize(&request)
            do {
                let health: AIHealth = try await send(request)
                baseURL = base
                return health
            } catch let error as AIError {
                if case .server = error { throw error } // wrong code etc.: no point trying the other address
                lastError = error
            } catch {
                lastError = AIError.unreachable
            }
        }
        throw lastError
    }

    /// `faces`: optional boxes the user tapped, each [x, y, width, height] as fractions of the photo.
    func submit(photo: UIImage, prompt: String, seconds: Double, faces: [[Double]] = []) async throws -> AIJob {
        let base = try await ensureBase()
        let image = MediaStore.normalize(photo, maxPixel: 1280)
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { throw AIError.server("The photo couldn't be prepared.") }

        let boundary = "HuaiNian-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("prompt", prompt)
        field("seconds", String(format: "%.1f", seconds))
        if !faces.isEmpty, let json = try? JSONEncoder().encode(faces), let text = String(data: json, encoding: .utf8) {
            field("faces", text)
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(jpeg)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: base.appendingPathComponent("generate"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 60
        authorize(&request)
        return try await send(request)
    }

    func job(_ id: String) async throws -> AIJob {
        let base = try await ensureBase()
        var request = URLRequest(url: base.appendingPathComponent("jobs/\(id)"))
        authorize(&request)
        return try await send(request)
    }

    /// Downloads the finished MP4 into a temporary file.
    func downloadVideo(_ id: String) async throws -> URL {
        let base = try await ensureBase()
        var request = URLRequest(url: base.appendingPathComponent("jobs/\(id)/video"))
        request.timeoutInterval = 120
        authorize(&request)
        let (temp, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AIError.server("The video couldn't be downloaded.")
        }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("ai-\(id).mp4")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
        return destination
    }

    // MARK: Helpers

    private func ensureBase() async throws -> URL {
        if let baseURL { return baseURL }
        try await connect()
        guard let baseURL else { throw AIError.unreachable }
        return baseURL
    }

    private func authorize(_ request: inout URLRequest) {
        request.setValue(config.token, forHTTPHeaderField: "X-HuaiNian-Token")
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIError.unreachable
        }
        guard let http = response as? HTTPURLResponse else { throw AIError.unreachable }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 {
                throw AIError.server("The pairing code is wrong. Pair this phone again.")
            }
            let message = (try? JSONDecoder().decode(ServerErrorDetail.self, from: data))?.detail
            throw AIError.server(message ?? "The AI server returned error \(http.statusCode).")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AIError.server("The AI server sent an unexpected reply. Update the server app.")
        }
    }
}
