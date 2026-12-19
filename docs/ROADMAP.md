# Implementation roadmap

## Phase 1: secure foundation

- Replace HTTP with TLS 1.3 and certificate pinning.
- Add stable cryptographic device identities and platform keystore integration.
- Persist trusted devices and revocable per-device permissions.
- Add pairing throttling, expiry enforcement, token renewal, and security tests.

## Phase 2: file sharing parity

- Implement PC-to-phone transfer with a mobile receive service and platform storage permissions.
- Add pause/resume using chunk IDs and verified offsets.
- Add transfer progress events, estimated time remaining, cancellation, and history persistence.
- Add folder transfer with explicit platform support checks.

## Phase 3: remote viewing

- Add Windows Graphics Capture with user-visible capture permission.
- Add hardware video encoding and a direct LAN WebRTC media transport.
- Implement local signaling without a cloud service.
- Measure real-device end-to-end latency and frame rate.

## Phase 4: remote input

- Add granular mouse and keyboard permission controls.
- Implement Windows input simulation behind an authenticated active session.
- Add mobile direct-touch and trackpad modes.
- Revoke permissions immediately and test revocation during active sessions.

## Phase 5: release hardening

- Add persistent session indicators, Windows tray controls, and signed installers.
- Test with a real Windows PC, Android phone, iPhone, and multiple router configurations.
- Publish test reports with real results. Do not mark untested functionality complete.
