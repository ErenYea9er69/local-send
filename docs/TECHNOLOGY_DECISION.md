# Technology decision record

Date: 2026-12-19

## Decision

Keep the current stack:

- Windows desktop: Tauri 2, Rust, React, TypeScript.
- Android and iOS: Flutter and Dart.
- Small platform-specific code: Kotlin for Android Wi-Fi multicast lock handling; Swift may be needed for iOS-only system integrations later.

Do not rewrite the mobile client in Python or the desktop client in another language at this stage.

## Why this is the best current fit

### Windows desktop

Rust already owns the network listener, UDP discovery, streamed file writes, and SHA-256 hashing. Tokio provides async TCP/UDP and filesystem I/O. Tauri uses the operating system's WebView, so the desktop package does not need to ship a separate Chromium runtime. React and TypeScript handle presentation. That frontend is not on the critical path for bulk file transfer.

C#/.NET would be a credible alternative for a Windows-only product with deep Windows UI and system integration. It does not have evidence of higher LAN throughput for this workload. The project may later use Rust FFI or a focused Windows-native module for screen capture and input, without replacing the desktop shell.

### Mobile

Flutter's release builds AOT-compile Dart to native machine code. The current upload path uses `MultipartFile.fromPath`, which represents a file as a stream from its disk path, rather than first converting the entire file into a byte array. For this app, sustained throughput will depend mainly on Wi-Fi/Ethernet quality, TCP/TLS behavior, disk I/O, buffer sizes, and backpressure. There is no measured evidence that a Python rewrite would improve it.

LocalSend is a close production reference: its cross-platform LAN file-sharing app uses Flutter and a local REST/HTTPS protocol. Kivy can package Python apps for Android, but it does not remove the need for native Android/iOS integrations for multicast, background behavior, media codecs, or system-level remote-control features.

### Targeted native integration

The previous Android discovery code opened a Dart UDP multicast socket but did not acquire Android's `WifiManager.MulticastLock`. Android documents that Wi-Fi can filter multicast packets unless an app holds this lock on applicable OS versions. The updated setup script generates a small Kotlin bridge and the Flutter client holds the lock only while foregrounded. The mobile client also uses the UDP packet source address as the PC address, avoiding reliance on one possibly incorrect advertised IP on multi-interface networks.

## What has not been proven

No transfer-throughput comparison between Rust, C#, Python, Flutter, Kotlin, or other alternatives has been run. No full release build or physical-device LAN test was possible in this environment because Rust/Cargo, Flutter/Dart, Android SDK/ADB, and the target devices are unavailable. The stack decision is based on platform capabilities and the project's architecture, not a fabricated benchmark.

## Benchmark gate before further optimization

Run these tests on the same Windows PC, Android phone, router, and file set:

1. Transfer 1 GiB and 5 GiB files in both directions once each, then repeat each run three times.
2. Record median MB/s, total time, sender/receiver CPU, peak RAM, and final SHA-256 equality.
3. Compare Wi-Fi and Ethernet where possible. Record router model, Wi-Fi band, signal strength, negotiated link rate, and whether VPN or client isolation is enabled.
4. For remote-control work, measure capture-to-display latency, input-to-visible-response latency, dropped frames, CPU, and battery at 720p and 1080p.
5. Change a language or transport only when a repeatable result identifies it as the bottleneck. Keep the same protocol and test conditions across candidates.

## Release blockers

- Replace prototype HTTP with TLS 1.3 and certificate fingerprint verification before sending sensitive files.
- Enforce real token expiry and per-device authorization. The current prototype response advertises an expiry but the server does not enforce it.
- Add upload size and concurrency limits, remove partial files after failed transfers, and add interrupt/resume support.
- Test multicast on actual Android and iOS devices. iOS multicast needs Apple's entitlement and a correctly signed provisioning profile.
- Do not enable remote screen or input endpoints until explicit PC approval, granular permissions, session revocation, and security tests work end to end.

## Primary references

- Tauri architecture: https://v2.tauri.app/concept/architecture/
- Flutter execution model and Dart AOT compilation: https://docs.flutter.dev/resources/faq
- Flutter platform channels for targeted native APIs: https://docs.flutter.dev/platform-integration/platform-channels
- Dart UDP datagram source address: https://api.dart.dev/dart-io/Datagram-class.html
- `http.MultipartFile.fromPath`: https://pub.dev/documentation/http/latest/http/MultipartFile-class.html
- Android Wi-Fi multicast lock: https://developer.android.com/reference/android/net/wifi/WifiManager.MulticastLock
- Android 17 local network permission: https://developer.android.com/privacy-and-security/local-network-permission
- Apple local-network and multicast entitlement rules: https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
- LocalSend project and its Flutter-based LAN transfer design: https://github.com/localsend/localsend
