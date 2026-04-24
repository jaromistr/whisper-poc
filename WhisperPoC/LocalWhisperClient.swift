import Foundation

enum WhisperPoCError: LocalizedError {
    case invalidURL
    case invalidResponse
    case serverError(Int, String)
    case connectionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:                     return "Neplatná URL endpointu"
        case .invalidResponse:                return "Neplatná odpověď od serveru"
        case .serverError(let code, let msg): return "HTTP \(code): \(msg)"
        case .connectionFailed(let msg):      return "Nelze se připojit k serveru: \(msg)"
        }
    }
}

struct LocalWhisperClient {

    /// POST WAV audio to a whisper.cpp server.
    ///
    /// whisper.cpp exposes `POST /inference` (NOT the OpenAI path `/v1/audio/transcriptions`).
    /// Accepts multipart/form-data: `file`, `response_format`, optional `language`, `prompt`, `temperature`.
    ///
    /// - Parameters:
    ///   - audioData: raw WAV bytes (16-bit PCM, mono, 16 kHz preferred)
    ///   - endpointURL: base URL of the server, e.g. `http://localhost:8080`
    ///   - language: ISO 639-1 code (e.g. `cs`, `en`); `nil` = auto-detect
    /// - Returns: transcribed text (response_format=text)
    static func transcribe(
        audioData: Data,
        endpointURL: String,
        language: String? = nil
    ) async throws -> String {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(trimmed)/inference") else {
            throw WhisperPoCError.invalidURL
        }

        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"

        let boundary = "WhisperPoCBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append(field(name: "response_format", value: "text", boundary: boundary))
        if let language, !language.isEmpty {
            body.append(field(name: "language", value: language, boundary: boundary))
        }
        body.append(file(name: "file", filename: "audio.wav", mimeType: "audio/wav", data: audioData, boundary: boundary))
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw WhisperPoCError.connectionFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw WhisperPoCError.invalidResponse
        }

        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw WhisperPoCError.serverError(http.statusCode, msg)
        }

        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Optional health check. whisper.cpp server exposes GET /health returning 200.
    static func healthCheck(endpointURL: String) async -> Bool {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "\(trimmed)/health") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 3)
        req.httpMethod = "GET"
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: - Multipart helpers

    private static func field(name: String, value: String, boundary: String) -> Data {
        var d = Data()
        d.append("--\(boundary)\r\n".data(using: .utf8)!)
        d.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
        d.append("\(value)\r\n".data(using: .utf8)!)
        return d
    }

    private static func file(name: String, filename: String, mimeType: String, data: Data, boundary: String) -> Data {
        var d = Data()
        d.append("--\(boundary)\r\n".data(using: .utf8)!)
        d.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        d.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        d.append(data)
        d.append("\r\n".data(using: .utf8)!)
        return d
    }
}
