import ReplayKit
import CoreImage
import UIKit

/// Receives the system screen broadcast (user starts it once; iOS shows the
/// red recording indicator the whole time). Every `nextSeconds` it sends one
/// downscaled JPEG frame to the Quiz server on master. Latest-only: a frame
/// is dropped while a request is in flight. Near-identical frames are skipped.
final class SampleHandler: RPBroadcastSampleHandler {
    private var serverURL = QuizDefaults.serverURL
    private var model = QuizDefaults.model
    private var nextSeconds = QuizDefaults.nextSeconds
    private var lastSent = Date.distantPast
    private var inFlight = false
    private var lastThumb: [UInt8]?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let queue = DispatchQueue(label: "quiz.frame", qos: .userInitiated)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        fetchConfig()
    }

    override func broadcastFinished() {}

    private func fetchConfig() {
        guard let url = URL(string: serverURL + "/config") else { return }
        var req = URLRequest(url: url); req.timeoutInterval = 3
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self, let data,
                  let cfg = try? JSONDecoder().decode(ServerConfig.self, from: data)
            else { return }
            self.nextSeconds = max(1, cfg.next_seconds)
            self.model = cfg.model
        }.resume()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, !inFlight,
              Date().timeIntervalSince(lastSent) >= nextSeconds,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        lastSent = Date()
        inFlight = true
        queue.async { [weak self] in
            defer { self?.inFlight = false }
            guard let self, let jpeg = self.makeJPEG(pixelBuffer) else { return }
            if self.isDuplicate(jpeg) { return }
            self.post(jpeg)
        }
    }

    /// Downscale to max width 1000 (extension memory cap is ~50 MB) + JPEG.
    private func makeJPEG(_ pixelBuffer: CVPixelBuffer) -> Data? {
        var image = CIImage(cvPixelBuffer: pixelBuffer)
        let w = image.extent.width
        if w > 1000 {
            let s = 1000 / w
            image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        guard let cg = ciContext.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.65)
    }

    /// Cheap dedupe: 16x16 grayscale thumbnail, skip if almost unchanged.
    private func isDuplicate(_ jpeg: Data) -> Bool {
        guard let img = UIImage(data: jpeg)?.cgImage else { return false }
        var pixels = [UInt8](repeating: 0, count: 256)
        guard let ctx = CGContext(data: &pixels, width: 16, height: 16,
                                  bitsPerComponent: 8, bytesPerRow: 16,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        defer { lastThumb = pixels }
        guard let last = lastThumb else { return false }
        let diff = zip(pixels, last).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / 256
        return diff < 3
    }

    private func post(_ jpeg: Data) {
        guard let url = URL(string: serverURL + "/frame") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = jpeg
        req.timeoutInterval = 120
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue(model, forHTTPHeaderField: "X-Model")
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            // Server echoes current Next setting so changes apply live.
            if let http = resp as? HTTPURLResponse,
               let v = http.value(forHTTPHeaderField: "X-Next-Seconds"),
               let secs = Double(v) { self?.nextSeconds = max(1, secs) }
            sem.signal()
        }.resume()
        sem.wait()
    }
}
