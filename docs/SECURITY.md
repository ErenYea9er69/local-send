# Security status and threat model

## Current status: prototype only

The code includes a short-lived pairing code and bearer-token check for the upload endpoint. That does not make the current transport secure.

Current gaps:

- HTTP is unencrypted. A device with LAN visibility may observe pairing requests, tokens, and file contents.
- The pairing code is shown in the PC UI and expires after ten minutes, but the prototype does not include a production-grade rate limiter.
- Tokens live in process memory. They are not stored in a platform keystore and do not survive restarts.
- Discovery beacons are unauthenticated and spoofable. A discovered device is only a candidate.
- The current receiver uses one in-memory permission toggle for all paired devices.
- There is no signed update mechanism, secure installer, or security audit.

## Required before release

1. Use TLS 1.3 with a device certificate and verify its fingerprint during pairing.
2. Persist each device's public identity and trust decision. Keep private keys in Windows DPAPI / Credential Manager, Android Keystore, and iOS Keychain.
3. Add constant-time secret comparisons, pairing attempt throttling, one-time pairing challenges, and token rotation.
4. Scope every permission to a device and session. Revoke access immediately.
5. Add a native Windows approval dialog for each remote-control request.
6. Make the active remote session visible at all times and provide a local disconnect control.
7. Bind to the correct network interfaces and apply private-network firewall rules.
8. Test unpaired access, token expiry, replay, malformed multipart requests, path traversal, and interrupted transfers.

Do not expose TCP port 45874 to the public internet. Do not use this prototype for confidential data on an untrusted network.
