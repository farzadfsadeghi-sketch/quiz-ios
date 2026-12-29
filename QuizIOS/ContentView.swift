import SwiftUI
import ReplayKit
import AVFoundation

struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        v.preferredExtension = QuizDefaults.broadcastBundleID
        v.showsMicrophoneButton = false
        return v
    }
    func updateUIView(_ v: RPSystemBroadcastPickerView, context: Context) {}
}

struct ContentView: View {
    @AppStorage("serverURL") private var serverURL = QuizDefaults.serverURL
    @AppStorage("nextSeconds") private var nextSeconds = QuizDefaults.nextSeconds
    @AppStorage("model") private var model = QuizDefaults.model
    @State private var answer = ""
    @State private var status = "Not started"
    @State private var pip = AnswerPiP()
    @State private var poller: Timer?

    private let models: [(label: String, tag: String)] = [
        ("8B (fast)", "qwen3-vl:8b"),
        ("32B (accurate, slower)", "qwen3-vl:32b"),
        ("30B-A3B (fast MoE)", "qwen3-vl:30b-a3b-instruct"),
        ("32B Instruct (faster)", "qwen3-vl:32b-instruct"),
        ("ChatGPT (browser on master)", "chatgpt"),
    ]

    var body: some View {
        VStack(spacing: 18) {
            Text("Quiz").font(.largeTitle.bold())
            Text(answer.isEmpty ? "—" : answer)
                .font(.system(size: 64, weight: .bold)).minimumScaleFactor(0.4)
            Text(status).foregroundStyle(.secondary)

            Stepper("Next (s): \(Int(nextSeconds))", value: $nextSeconds,
                    in: 1...30, step: 1)
            Picker("Model", selection: $model) {
                ForEach(models, id: \.tag) { Text($0.label).tag($0.tag) }
            }
            TextField("Server (master Tailscale)", text: $serverURL)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            HStack(spacing: 24) {
                VStack { BroadcastPicker().frame(width: 60, height: 60)
                         Text("Start broadcast").font(.caption) }
                Button("Answer window (PiP)") { startPiP() }
                    .buttonStyle(.borderedProminent)
            }
            Button("Save settings to server") { saveConfig() }
            Text("1) Tap Start broadcast, choose Quiz, Start Broadcast. "
                 + "2) Tap Answer window. 3) Switch to the question app. "
                 + "The red recording indicator stays visible while Quiz runs. "
                 + "Stop from the red indicator or Control Center.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .onAppear { startPolling() }
        .onDisappear { poller?.invalidate() }
    }

    private func startPiP() {
        // PiP needs an active audio session to keep running in background.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first?.windows.first {
            pip.setup(in: window)
        }
        pip.answer = answer.isEmpty ? "Quiz" : answer
        pip.start()
        status = "PiP started — switch to the question app"
    }

    private func startPolling() {
        poller?.invalidate()
        poller = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard let url = URL(string: serverURL + "/latest") else { return }
            URLSession.shared.dataTask(with: url) { data, _, _ in
                guard let data,
                      let latest = try? JSONDecoder().decode(LatestAnswer.self, from: data)
                else { return }
                DispatchQueue.main.async {
                    if !latest.answer.isEmpty, latest.answer != answer {
                        answer = latest.answer
                        pip.answer = latest.answer
                    }
                    if !latest.error.isEmpty { status = "Server: \(latest.error)" }
                }
            }.resume()
        }
    }

    private func saveConfig() {
        guard let url = URL(string: serverURL + "/config") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(
            ServerConfig(next_seconds: nextSeconds, model: model))
        URLSession.shared.dataTask(with: req) { _, resp, err in
            DispatchQueue.main.async {
                status = err == nil && (resp as? HTTPURLResponse)?.statusCode == 200
                    ? "Settings saved" : "Could not reach server — is master awake and Tailscale on?"
            }
        }.resume()
    }
}
