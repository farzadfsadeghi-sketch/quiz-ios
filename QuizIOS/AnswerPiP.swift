import AVKit
import UIKit

/// Floating answer window. iOS has no general overlay API; Picture in
/// Picture over a sample-buffer layer is the closest supported mechanism.
/// We render the answer text into video frames and enqueue them.
final class AnswerPiP: NSObject, AVPictureInPictureControllerDelegate {
    let displayLayer = AVSampleBufferDisplayLayer()
    private var controller: AVPictureInPictureController?
    private(set) var isActive = false
    var answer = "Quiz" { didSet { enqueueFrame() } }
    private var timer: Timer?

    func setup(in view: UIView) {
        displayLayer.frame = CGRect(x: 0, y: 0, width: 300, height: 150)
        displayLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(displayLayer)
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        controller = AVPictureInPictureController(contentSource: source)
        controller?.delegate = self
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
    }

    func start() {
        enqueueFrame()
        controller?.startPictureInPicture()
        // Keep frames flowing so PiP does not consider playback stalled.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.enqueueFrame()
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        controller?.stopPictureInPicture()
    }

    func pictureInPictureControllerDidStartPictureInPicture(
        _ c: AVPictureInPictureController) { isActive = true }
    func pictureInPictureControllerDidStopPictureInPicture(
        _ c: AVPictureInPictureController) { isActive = false; timer?.invalidate() }

    private func enqueueFrame() {
        let size = CGSize(width: 600, height: 300)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            let text = answer.isEmpty ? "…" : answer
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 110),
                .foregroundColor: UIColor.white,
            ]
            let ts = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(
                at: CGPoint(x: (size.width - ts.width) / 2,
                            y: (size.height - ts.height) / 2),
                withAttributes: attrs)
        }
        guard let cg = image.cgImage,
              let buffer = makePixelBuffer(cg, size: size),
              let sample = makeSampleBuffer(buffer) else { return }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(sample)
    }

    private func makePixelBuffer(_ cg: CGImage, size: CGSize) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferCGImageCompatibilityKey as String: true,
                                    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                                  kCVPixelFormatType_32ARGB, attrs as CFDictionary, &pb)
                == kCVReturnSuccess, let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width),
            height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        return pb
    }

    private func makeSampleBuffer(_ pb: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb,
            formatDescriptionOut: &format) == noErr, let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: 1, preferredTimescale: 600),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pb,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

extension AnswerPiP: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(
        _ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(
        _ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    didTransitionToRenderSize size: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    skipByInterval interval: CMTime,
                                    completion: @escaping () -> Void) { completion() }
}
