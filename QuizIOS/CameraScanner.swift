import AVFoundation
import CoreImage
import Combine
import SwiftUI
import UIKit

/// Captures still JPEG frames from the rear camera and posts them to the
/// existing private Quiz /frame endpoint. It does not record the screen.
final class CameraScanner: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published private(set) var status = "Camera starting…"
    @Published private(set) var isRunning = false
    @Published private(set) var lastCapture = "No image sent yet"
    @Published private(set) var answerText = "—"

    private let sessionQueue = DispatchQueue(label: "quiz.camera.session")
    private let frameQueue = DispatchQueue(label: "quiz.camera.frames")
    private let context = CIContext()
    private var isConfigured = false

    // All of these fields are only accessed on frameQueue.
    private var endpoint = QuizDefaults.serverURL
    private var selectedModel = QuizDefaults.model
    private var interval = QuizDefaults.nextSeconds
    private var timeoutSeconds = 180.0
    private var lastCompleted = Date.distantPast
    private var requestInFlight = false

    func updateSettings(serverURL: String, model: String, seconds: Double, timeout: Double) {
        frameQueue.async {
            self.endpoint = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
            self.selectedModel = model
            self.interval = max(1, seconds)
            self.timeoutSeconds = max(10, timeout)
        }
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] permitted in
                if permitted {
                    self?.configureAndRun()
                } else {
                    self?.publishStatus("Camera access denied — enable it in Settings")
                }
            }
        case .denied, .restricted:
            publishStatus("Camera access denied — enable it in Settings")
        @unknown default:
            publishStatus("Camera authorization unavailable")
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    /// Keep the transmitted JPEG aligned with the landscape camera preview.
    func setLandscapeOrientation() {
        let interface = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.interfaceOrientation
        let orientation: AVCaptureVideoOrientation =
            interface == .landscapeLeft ? .landscapeLeft : .landscapeRight

        sessionQueue.async {
            for output in self.session.outputs {
                if let connection = output.connection(with: .video),
                   connection.isVideoOrientationSupported {
                    connection.videoOrientation = orientation
                }
            }
        }
    }

    private func configureAndRun() {
        sessionQueue.async {
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                defer { self.session.commitConfiguration() }
                guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                            for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: camera),
                      self.session.canAddInput(input) else {
                    self.publishStatus("Rear camera unavailable")
                    return
                }
                self.session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: self.frameQueue)
                guard self.session.canAddOutput(output) else {
                    self.publishStatus("Camera capture unavailable")
                    return
                }
                self.session.addOutput(output)
                if let connection = output.connection(with: .video),
                   connection.isVideoOrientationSupported {
                    connection.videoOrientation = .landscapeRight
                }
                self.isConfigured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            let running = self.session.isRunning
            DispatchQueue.main.async {
                self.isRunning = running
                self.status = running ? "Camera active — scanning questions" : "Camera unavailable"
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard !requestInFlight,
              now.timeIntervalSince(lastCompleted) >= interval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }

        requestInFlight = true
        DispatchQueue.main.async { self.answerText = "Still processing..." }

        var image = CIImage(cvPixelBuffer: pixelBuffer)
        let width = image.extent.width
        if width > 1200 {
            let scale = 1200 / width
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        guard let jpeg = context.jpegRepresentation(
            of: image, colorSpace: CGColorSpaceCreateDeviceRGB(),
            options: [:]
        ) else {
            requestInFlight = false
            lastCompleted = Date()
            publishFailure("Could not capture camera image")
            return
        }

        let server = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: server + "/frame"),
              url.scheme == "http" || url.scheme == "https" else {
            requestInFlight = false
            lastCompleted = Date()
            publishFailure("Invalid server URL")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = jpeg
        request.timeoutInterval = timeoutSeconds
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(selectedModel, forHTTPHeaderField: "X-Model")

        publishStatus("Sending camera image…")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
            let parsed = data.flatMap { try? JSONDecoder().decode(LatestAnswer.self, from: $0) }
            let receivedAnswer = httpStatus == 200 ? parsed?.answer : nil

            if let receivedAnswer, !receivedAnswer.isEmpty {
                DispatchQueue.main.async {
                    self.answerText = receivedAnswer
                    self.lastCapture = Date().formatted(date: .omitted, time: .standard)
                    self.status = "Answer received"
                }
            } else {
                let description: String
                if (error as? URLError)?.code == .timedOut {
                    description = "Timeout after \(Int(self.timeoutSeconds)) seconds"
                } else if let error {
                    description = "Connection: \(error.localizedDescription)"
                } else {
                    description = "Server error \(httpStatus)"
                }
                self.publishFailure(description)
            }
            // Start the Next(s) delay after receiving an answer or timing out.
            self.frameQueue.async {
                self.lastCompleted = Date()
                self.requestInFlight = false
            }
        }.resume()
    }

    private func publishFailure(_ description: String) {
        DispatchQueue.main.async {
            self.answerText = "—"
            self.status = description
        }
    }

    private func publishStatus(_ text: String) {
        DispatchQueue.main.async { self.status = text }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: CameraPreviewView, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
    }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let connection = previewLayer.connection,
              connection.isVideoOrientationSupported else { return }
        connection.videoOrientation =
            window?.windowScene?.interfaceOrientation == .landscapeLeft
                ? .landscapeLeft : .landscapeRight
    }
}
