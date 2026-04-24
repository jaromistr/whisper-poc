import SwiftUI

struct ContentView: View {
    @StateObject private var recorder = AudioRecorder()

    @State private var endpointURL: String = "http://localhost:8080"
    @State private var language: String = "cs"
    @State private var transcription: String = ""
    @State private var errorMessage: String? = nil

    @State private var isRecording: Bool = false
    @State private var isProcessing: Bool = false
    @State private var recordingDuration: TimeInterval = 0
    @State private var durationTimer: Timer? = nil

    @State private var serverHealth: ServerHealth = .unknown

    enum ServerHealth {
        case unknown, reachable, unreachable
        var label: String {
            switch self {
            case .unknown:     return "neotestováno"
            case .reachable:   return "dostupný ✓"
            case .unreachable: return "nedostupný ✗"
            }
        }
        var color: Color {
            switch self {
            case .unknown:     return .secondary
            case .reachable:   return .green
            case .unreachable: return .red
            }
        }
    }

    private var statusText: String {
        if isProcessing { return "Zpracovávám…" }
        if isRecording  { return String(format: "Nahrávám  %02d:%02d", Int(recordingDuration) / 60, Int(recordingDuration) % 60) }
        return "Idle"
    }

    private var statusColor: Color {
        if isProcessing { return .blue }
        if isRecording  { return .red }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 20))
                    .foregroundStyle(.blue)
                Text("WhisperPoC")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(serverHealth.color)
                        .frame(width: 8, height: 8)
                    Text("server \(serverHealth.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Test") { Task { await checkHealth() } }
                        .controlSize(.mini)
                }
            }

            Divider()

            // Endpoint + model
            VStack(alignment: .leading, spacing: 4) {
                Text("Endpoint URL")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("http://localhost:8080", text: $endpointURL)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                    .onChange(of: endpointURL) { _, _ in serverHealth = .unknown }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Jazyk (ISO 639-1, prázdné = auto-detect)")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("cs", text: $language)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                    .autocorrectionDisabled()
            }

            // Record button
            HStack {
                Spacer()
                Button {
                    toggleRecording()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 22))
                        Text(isRecording ? "Stop & Transcribe" : "Start Recording")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(minWidth: 220)
                    .background(isRecording ? Color.red : Color.blue)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
                .keyboardShortcut(.space, modifiers: [])
                Spacer()
            }

            // Status
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusText)
                    .font(.system(size: 13))
                    .foregroundStyle(statusColor)
                Spacer()
                if !transcription.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(transcription, forType: .string)
                    } label: {
                        Label("Kopírovat", systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)
                }
            }

            // Transcription output
            VStack(alignment: .leading, spacing: 4) {
                Text("Výstup")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    Text(transcription.isEmpty ? "(zatím nic)" : transcription)
                        .font(.system(size: 14))
                        .foregroundStyle(transcription.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(minHeight: 120)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25))
                )
            }

            // Error
            if let errorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .task { await checkHealth() }
    }

    // MARK: - Actions

    private func toggleRecording() {
        if isRecording {
            stopAndTranscribe()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        errorMessage = nil
        transcription = ""
        Task {
            do {
                try await recorder.startRecording()
                await MainActor.run {
                    isRecording = true
                    recordingDuration = 0
                    startDurationTimer()
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func stopAndTranscribe() {
        stopDurationTimer()
        let wav = recorder.stopRecording()
        isRecording = false

        guard wav.count > 44 else {
            errorMessage = "Záznam je prázdný (WAV má jen hlavičku). Zkontroluj mikrofon."
            return
        }

        isProcessing = true
        Task {
            do {
                let text = try await LocalWhisperClient.transcribe(
                    audioData: wav,
                    endpointURL: endpointURL,
                    language: language.isEmpty ? nil : language
                )
                await MainActor.run {
                    transcription = text
                    isProcessing = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isProcessing = false
                }
            }
        }
    }

    private func checkHealth() async {
        let ok = await LocalWhisperClient.healthCheck(endpointURL: endpointURL)
        await MainActor.run {
            serverHealth = ok ? .reachable : .unreachable
        }
    }

    // MARK: - Duration timer

    private func startDurationTimer() {
        durationTimer?.invalidate()
        let start = Date()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }
}

#Preview {
    ContentView()
}
