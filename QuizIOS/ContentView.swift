import SwiftUI
import AVFoundation

/// Landscape-first interface matching the hand-drawn Quiz control layout.
struct ContentView: View {
    @AppStorage("serverURL") private var serverURL = QuizDefaults.serverURL
    @AppStorage("nextSeconds") private var nextSeconds = QuizDefaults.nextSeconds
    @AppStorage("model") private var model = QuizDefaults.model
    @AppStorage("timeoutSeconds") private var timeoutSeconds = 180.0
    @StateObject private var camera = CameraScanner()
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = "Not started"
    @State private var pip = AnswerPiP()
    @State private var advancedOpen = false

    private let models: [(label: String, tag: String)] = [
        ("8B (fast)", "qwen3-vl:8b"),
        ("32B (accurate)", "qwen3-vl:32b"),
        ("30B-A3B (MoE)", "qwen3-vl:30b-a3b-instruct"),
        ("32B Instruct", "qwen3-vl:32b-instruct"),
        ("ChatGPT (Master)", "chatgpt"),
        ("Interview", "interview")
    ]

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 16) {
                    resultsPanel
                        .frame(width: max(200, geometry.size.width * 0.44),
                               alignment: .topLeading)
                    controlPanel
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            syncCameraSettings()
            camera.setLandscapeOrientation()
            camera.start()
        }
        .onDisappear {
            camera.stop()
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.orientationDidChangeNotification)) { _ in
            camera.setLandscapeOrientation()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                syncCameraSettings()
                camera.setLandscapeOrientation()
                camera.start()
            } else {
                camera.stop()
            }
        }
        .onChange(of: serverURL) { _ in syncCameraSettings() }
        .onChange(of: nextSeconds) { _ in syncCameraSettings() }
        .onChange(of: model) { _ in syncCameraSettings() }
        .onChange(of: timeoutSeconds) { _ in syncCameraSettings() }
        .onReceive(camera.$answerText) { newAnswer in
            pip.answer = newAnswer
        }
    }

    private var resultsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Quiz")
                .font(.system(size: 38, weight: .bold))
                .lineLimit(1)

            Rectangle()
                .fill(Color.secondary.opacity(0.5))
                .frame(height: 1)

            Text(camera.answerText)
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.4)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .accessibilityLabel("Quiz answer")

            HStack(spacing: 6) {
                Image(systemName: "camera")
                Text("Live Camera")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Circle()
                    .fill(camera.isRunning ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(camera.isRunning ? "LIVE" : "OFF")
                    .font(.caption.weight(.bold))
            }

            CameraPreview(session: camera.session)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("Live landscape rear camera preview")

            Text(camera.status.hasPrefix("Server") ? "Camera server error" : camera.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text("Next (s):")
                    .font(.headline)
                Text("\(Int(nextSeconds))")
                    .font(.title2.monospacedDigit().bold())
                    .frame(minWidth: 28)
                Spacer(minLength: 0)
                Button {
                    nextSeconds = max(1, nextSeconds - 1)
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 30, height: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Decrease next seconds")

                Button {
                    nextSeconds = min(30, nextSeconds + 1)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 30, height: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Increase next seconds")
            }

            HStack(spacing: 8) {
                Text("Model")
                    .font(.headline)
                Spacer(minLength: 4)
                Picker("Model", selection: $model) {
                    ForEach(models, id: \.tag) { option in
                        Text(option.label).tag(option.tag)
                    }
                }
                .pickerStyle(.menu)
                .lineLimit(1)
                .accessibilityLabel("Select model")
            }

            Button {
                if camera.isRunning {
                    camera.stop()
                } else {
                    camera.start()
                }
            } label: {
                Label(camera.isRunning ? "Pause Camera" : "Start Camera",
                      systemImage: camera.isRunning ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)

            Button(action: saveConfig) {
                Label("Save settings", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)

            DisclosureGroup("Settings", isExpanded: $advancedOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Stepper(value: $timeoutSeconds, in: 10...300, step: 10) {
                        Text("Timeout: \(Int(timeoutSeconds)) s")
                    }
                    .accessibilityLabel("Response timeout seconds")

                    TextField("Server URL", text: $serverURL)
                        .font(.caption.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Answer window (PiP)", action: startPiP)
                        .buttonStyle(.bordered)

                    Text(status.hasPrefix("Server:") ?
                         "Server error — check Master" : status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.top, 8)
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func syncCameraSettings() {
        camera.updateSettings(serverURL: serverURL, model: model, seconds: nextSeconds, timeout: timeoutSeconds)
    }

    private func startPiP() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first?.windows.first {
            pip.setup(in: window)
        }
        pip.answer = camera.answerText
        pip.start()
        status = "PiP started — switch to the question app"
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
