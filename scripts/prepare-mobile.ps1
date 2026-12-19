$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "../apps/mobile")
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw "Install Flutter 3.38.1 or newer first." }
$temp = Join-Path $env:TEMP ("lanbridge-mobile-" + [guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $temp | Out-Null
Copy-Item "lib/main.dart" $temp
Copy-Item "pubspec.yaml" $temp
try {
  flutter create --platforms=android,ios --project-name lanbridge_mobile .
  Copy-Item (Join-Path $temp "main.dart") "lib/main.dart" -Force
  Copy-Item (Join-Path $temp "pubspec.yaml") "pubspec.yaml" -Force

  # The Android Wi-Fi stack can filter multicast packets unless the app holds
  # WifiManager.MulticastLock. The Dart client requests it only while foregrounded.
  $manifestPath = "android/app/src/main/AndroidManifest.xml"
  if (-not (Test-Path $manifestPath)) { throw "Flutter did not create $manifestPath" }
  $manifest = Get-Content $manifestPath -Raw
  $permissions = @(
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.CHANGE_WIFI_MULTICAST_STATE"
  )
  foreach ($permission in $permissions) {
    if ($manifest -notmatch [regex]::Escape("android:name=`"$permission`"")) {
      $manifest = [regex]::Replace(
        $manifest,
        '(<manifest\b[^>]*>)',
        ('$1' + "`r`n    <uses-permission android:name=`"$permission`" />"),
        1
      )
    }
  }
  # HTTP is used only by this prototype. Android blocks cleartext traffic by
  # default for modern targets, so opt in explicitly until TLS replaces HTTP.
  if ($manifest -notmatch 'android:usesCleartextTraffic=') {
    $manifest = [regex]::Replace(
      $manifest,
      '(<application\b[^>]*)(>)',
      '$1 android:usesCleartextTraffic="true"$2',
      1
    )
  }
  Set-Content -Path $manifestPath -Value $manifest -Encoding UTF8

  $mainActivity = Get-ChildItem "android/app/src/main/kotlin" -Filter "MainActivity.kt" -Recurse | Select-Object -First 1
  if (-not $mainActivity) { throw "Flutter did not create MainActivity.kt" }
  $packageLine = Select-String -Path $mainActivity.FullName -Pattern '^package\s+[A-Za-z0-9_.]+' | Select-Object -First 1
  if (-not $packageLine) { throw "Could not determine the generated Android package name" }
  $packageName = ($packageLine.Line -replace '^package\s+', '').Trim()
  $kotlin = @"
package $packageName

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.lanbridge/multicast"
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        try {
                            acquireMulticastLock()
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("MULTICAST_LOCK_FAILED", error.message, null)
                        }
                    }
                    "release" -> {
                        releaseMulticastLock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        multicastLock = wifiManager.createMulticastLock("LanBridge:discovery").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseMulticastLock() {
        multicastLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        multicastLock = null
    }

    override fun onDestroy() {
        releaseMulticastLock()
        super.onDestroy()
    }
}
"@
  Set-Content -Path $mainActivity.FullName -Value $kotlin -Encoding UTF8

  flutter pub get
} finally {
  Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "Flutter Android/iOS wrappers are ready. Android Wi-Fi multicast support is configured."
