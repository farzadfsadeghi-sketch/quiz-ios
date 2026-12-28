import Foundation

/// Shared by app + broadcast extension. No App Group is used (free Apple IDs
/// cannot provision App Groups): settings live on the server, the extension
/// fetches /config, the app polls /latest for the PiP answer.
enum QuizDefaults {
    // Master's Tailscale address. Change in app settings if it ever moves.
    static let serverURL = "http://100.95.91.112:8766"
    static let model = "qwen3-vl:32b-instruct"
    static let nextSeconds = 3.0
    static let broadcastBundleID = "com.farzad.quizios.broadcast"
}

struct ServerConfig: Codable {
    var next_seconds: Double
    var model: String
}

struct LatestAnswer: Codable {
    var answer: String
    var seq: Int
    var ts: Double
    var error: String
}
