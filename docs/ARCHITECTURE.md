# Architecture

## Applications

### Windows desktop

- Tauri 2 hosts the desktop window and exposes a small set of typed commands to React.
- React + TypeScript provides the interface.
- Rust owns discovery, HTTP request handling, file writes, hashing, and application state.
- The HTTP API binds to `0.0.0.0:45874` so a phone on the same LAN can reach it. This is why firewall scope and transport security matter.

### Mobile

- Flutter + Dart provides Android and iOS UI.
- `RawDatagramSocket` listens for the desktop discovery beacon.
- Android uses a small Kotlin platform-channel bridge to hold `WifiManager.MulticastLock` only while the app is foregrounded, because Android Wi-Fi can filter multicast packets otherwise.
- The mobile client uses the UDP datagram's source IP for the discovered PC address. This reflects the network interface that actually sent the beacon and avoids trusting a potentially wrong single-interface address chosen by the desktop.
- `package:http` sends pairing and multipart file-transfer requests.
- `file_picker` selects files and `MultipartFile.fromPath` uploads directly from disk instead of first creating a full in-memory byte array.

## LAN topology

| Protocol | Port | Purpose |
|---|---:|---|
| UDP multicast, `239.255.43.21` | 45873 | PC presence beacons |
| HTTP over TCP | 45874 | Health, pairing, and file upload endpoints |

The beacon contains only a device ID, device name, platform, IPv4 address, and API port. It does not contain a pairing code or token.

## API

- `GET /api/v1/health`: non-sensitive service status.
- `POST /api/v1/pair`: exchange the short-lived PC pairing code for a per-device bearer token.
- `POST /api/v1/files`: multipart file upload. Requires `Authorization: Bearer <token>` and PC receiving must be enabled.

The upload handler writes multipart chunks to disk and incrementally computes SHA-256. It does not intentionally buffer an entire file in memory.

## Identity and trust status

The PC creates a random process identity and a temporary pairing code at startup. The prototype grants an in-memory bearer token to a phone after a successful code exchange. It does not yet create a durable cryptographic device identity, store private keys in an OS keystore, or authenticate the PC certificate. Do not treat the current token exchange as production-grade pairing.

## Remote-control boundary

There are no screen capture, video streaming, mouse injection, keyboard injection, or clipboard endpoints in this starter. The UI says so. Add them only after TLS, device authentication, session authorization, explicit PC approval, permission revocation, and an always-visible session indicator are in place.
