# Platform setup notes

## Windows desktop

Tauri 2 uses the system WebView and Rust backend. Follow the current Tauri Windows prerequisites before building. On first run, Windows Firewall may ask whether to allow the app to communicate. Allow private networks only.

The Rust listener binds to all local IPv4 interfaces. The app's LAN-only intent is not a firewall boundary. Keep the Windows firewall enabled and do not create router port-forwarding rules.

## Android

The `scripts/prepare-mobile.ps1` helper adds these permissions to the generated `AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE" />
```

The generated Kotlin `MainActivity` exposes a small Flutter platform channel for `WifiManager.MulticastLock`. Flutter acquires it while the app is active and releases it when the app moves to the background or closes. Android documents that this lock allows an app to receive Wi-Fi multicast packets that the Wi-Fi stack would otherwise filter, and warns that holding it can increase battery use.

Android 17 adds a separate `ACCESS_LOCAL_NETWORK` runtime permission for apps targeting API 37 or higher. This project currently does not pin its target SDK. Before raising `targetSdk` to 37, add the permission to the manifest and request it at runtime before opening Dart sockets. Do not request it for apps targeting API 36 or lower; Android's current guidance says those apps receive local-network access through `INTERNET` permission. See the official Android local-network permission guidance.

The setup helper also sets `android:usesCleartextTraffic="true"` because the current prototype uses HTTP. This is an explicit security compromise. Remove it after TLS is implemented. Never ship a production build with broad cleartext LAN transport. Real-device testing remains required across Android versions and router configurations.

## iOS

Add the following keys to `ios/Runner/Info.plist`:

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>LanBridge discovers and connects to devices on your local network.</string>
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsArbitraryLoads</key>
  <true/>
</dict>
```

The broad App Transport Security exception exists only because the starter uses HTTP. Remove it when using properly configured HTTPS.

Multicast networking on iOS can require the Apple multicast networking entitlement and provisioning profile support. Without it, automatic UDP multicast discovery may fail. The manual IP field is the fallback. Do not claim iOS multicast discovery works on a device until it passes a real-device test with the appropriate entitlement.

## Real-device checks

Test with the actual Windows PC, Android phone, router, and iPhone. Check Wi-Fi client isolation, guest networks, VPNs, Ethernet/Wi-Fi combinations, DHCP changes, and firewall prompts. Simulator success does not prove LAN discovery works on physical devices.
