import SwiftUI
import ReplayKit
import AVFoundation

/// Apple's system broadcast control must remain tappable; a regular SwiftUI
/// button cannot replace it.
struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        view.preferredExtension = QuizDefaults.broadcastBundleID
        view.showsMicrophoneButton = false
        return view
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}
}

struct ContentView: View {
    @AppStorage("serverURL") private var serverURL = QuizDefaults.serverURL
    @AppStorage("nextSeconds") private var nextSeconds = QuizDefaults.nextSeconds
    @AppStorage("model") private var model = QuizDefaults.model
    @State private var answer = ""
    @State private var status = "Not started"
    @State private var pip = AnswerPiP()
    @State private var poller: Timer?

    // Match the Windows Quiz Test menu exactly.
    private let models: [(label: String, tag: String)] = [
        ("8B (fast)", "qwen3-vl:8b"),
        ("32B (accurate, slower)", "qwen3-vl:32b"),
        ("30B-A3B (fast MoE)", "qwen3-vl:30b-a3b-instruct"),
        ("32B Instruct (faster)", "qwen3-vl:32b-instruct"),
        ("ChatGPT (browser, manual)", "chatgpt"),
        ("Interview", "interview")
    ]

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 10) {
                    Text("Quiz")
                        .font(.largeTitle.bold())
                        .frame(maxWidth: .infinity)

                    Text(answer.isEmpty ? "—" : answer)
                        .font(.system(size: 58, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.35)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .multilineTextAlignment(.center)

                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.top, 8)

                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Next (s): \(Int(nextSeconds))")
                            .font(.body.weight(.medium))
                        Spacer(minLength: 12)
                        Stepper("Next interval", value: $nextSeconds,
                                in: 1...30, step: 1)
                            .labelsHidden()
                            .fixedSize()
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Model")
                            .font(.subheadline.weight(.semibold))
                        Picker("Model", selection: $model) {
                            ForEach(models, id: \.tag) { option in
                                Text(option.label).tag(option.tag)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Server URL")
                            .font(.subheadline.weight(.semibold))
                        TextField("http://100.95.91.112:8766", text: $serverURL)
                            .font(.system(.subheadline, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.done)
                            .accessibilityLabel("Server URL")
                    }
                }
                .padding(16)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 14) {
                    Text("Controls")
                        .font(.headline)

                    HStack(spacing: 14) {
                        BroadcastPicker()
                            .frame(width: 60, height: 60)
                            .accessibilityLabel("Start screen broadcast")
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Start broadcast")
                                .font(.body.weight(.semibold))
                            Text("Tap the icon to select Quiz Broadcast")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: startPiP) {
                        Label("Answer window (PiP)", systemImage: "pip")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .buttonStyle(.borderedProminent)

                    if model == "chatgpt" {
                        Button {
                            openURL(URL(string: "https://chatgpt.com")!)
                        } label: {
                            Label("Open ChatGPT in browser", systemImage: "safari")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("ChatGPT is not a local model. Use the browser manually; Quiz cannot automatically read ChatGPT answers without a separate integration.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button(action: saveConfig) {
                        Label("Save settings to server", systemImage: "square.and.arrow.up")
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(16)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))

                Text("1. Tap the broadcast icon, choose Quiz, and start broadcasting. 2. Tap Answer window. 3. Switch to the question app. The recording indicator stays visible while Quiz runs; stop recording using the indicator or Control Center.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 600)
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { startPolling() }
        .onDisappear { poller?.invalidate() }
    }

    private func startPiP() {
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
        if model == "chatgpt" {
            status = "ChatGPT browser mode: open it manually; local Quiz server remains unchanged."
            return
        }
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
