# Quiz iOS (separate from Windows Quiz; Golden Two/Three untouched)

Visible practice tool. Question on the iPhone, answer on the iPhone.

## How it works
1. In Quiz, tap **Start broadcast** → choose **Quiz** → **Start Broadcast**.
   iOS shows the red recording indicator the whole time; that is required
   and cannot (and must not) be hidden.
2. The ReplayKit broadcast extension sends one screen frame every
   **Next** seconds (default 3, adjustable 1–30) to the server on master.
   Frames are downscaled, near-duplicates skipped, and a frame is dropped
   while the model is still answering the previous one (latest-only).
3. The server asks the selected model and stores the latest answer.
   Picker (same choices as Windows Quiz): `qwen3-vl:8b` (fast),
   `qwen3-vl:32b` (accurate, slower), `qwen3-vl:30b-a3b-instruct`
   (fast MoE), `qwen3-vl:32b-instruct` (faster) — all Ollama on master —
   plus **ChatGPT (browser on master)**, which routes the frame through
   a visible Edge profile on master (no API, no API charges; one-time
   sign-in on master, see `server/README.md`).
4. Tap **Answer window (PiP)** before switching to the question app; the
   answer floats in a small Picture-in-Picture window over it and updates
   as new answers arrive. Drag/pinch it like any PiP window.
5. Stop: tap the red indicator, or Control Center → screen recording → Stop.

## Why no App Group
Free Apple IDs cannot provision App Groups, so app and extension do not
share a container. Settings live on the server (`/config`); the extension
fetches them at broadcast start and receives Next updates in response
headers; the app polls `/latest` once a second for the PiP answer.

## Server (on master)
See `server/README.md`. Not deployed yet — deploying changes master's
firewall/startup, which needs Farzad's explicit go-ahead first.

## Build + install without a Mac
The app must be compiled on macOS/Xcode. Route that needs no Mac of our own:

1. Push this folder to a GitHub repo (Farzad's account) and run the
   included workflow `.github/workflows/build-ios.yml` (free for public
   repos; macOS minutes are billed 10x on private repos). It produces
   `QuizIOS-unsigned.ipa`. **This build has not been run yet** — first run
   may surface Swift compile errors to fix.
2. Install AltStore Classic: AltServer on the Windows laptop + AltStore on
   the iPhone (altstore.io), same Wi-Fi. Enable Developer Mode on iPhone
   (Settings → Privacy & Security → Developer Mode, restart).
3. In AltStore, install the IPA, signing with a free Apple ID
   (a secondary Apple ID is safer than the main one).
4. Free Apple ID limits: app expires after **7 days** (AltStore refreshes
   automatically while AltServer runs on the same Wi-Fi), max **3**
   sideloaded apps (AltStore itself counts as one), max 10 App IDs
   (Quiz + its extension use 2). Cost: $0.
5. Trust the developer profile if prompted:
   Settings → General → VPN & Device Management.

### Paid alternative
Apple Developer Program, **$99/year**: TestFlight installs (builds last
90 days), no 7-day expiry, App Groups allowed. Still needs a Mac or the
cloud build above to compile and upload. Only worth it if weekly refresh
becomes annoying.

### With a Mac
`brew install xcodegen && xcodegen generate`, open `QuizIOS.xcodeproj`,
select a Personal Team, run on the iPhone. Same 7-day free limits.

## Limitations (honest list)
- Not compiled or device-tested yet: no Mac/Xcode in this environment.
  PiP-over-other-apps with a sample-buffer layer and the extension's
  ~50 MB memory cap are the two things to verify on first install.
- The PiP window is a video window: it can be moved/resized but not made
  click-through, and some apps (DRM video, banking) blank their content
  in broadcasts — frames then show black and answers will be wrong/empty.
- Answer latency = Next interval + model time on master; 32B can take
  several seconds, so effective rate is slower than every 3 s.
- Master must be awake, Ollama running, phone on Tailscale.
- Practice use only, where AI assistance is allowed.
