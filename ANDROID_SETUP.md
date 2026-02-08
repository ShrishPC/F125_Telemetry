# Android Configuration for F1 Telemetry Listener

This document covers the required Android configuration for UDP telemetry reception.

---

## AndroidManifest.xml Permissions

Add these permissions to your `android/app/src/main/AndroidManifest.xml`:

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    
    <!-- Required: Basic network access for UDP -->
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
    
    <!-- Optional: For background telemetry reception -->
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
    <uses-permission android:name="android.permission.WAKE_LOCK" />
    
    <application
        android:label="F1 Telemetry"
        ...>
        
        <!-- Keep screen on for dashboard display -->
        <!-- (Use this in landscape tablet mode) -->
        
    </application>
</manifest>
```

---

## Network Requirements

| Requirement | Details |
|-------------|---------|
| **WiFi Network** | Tablet must be on same network as game console/PC |
| **UDP Port** | Default 20777 (configurable in F1 game settings) |
| **Broadcast** | F1 broadcasts to all devices; no IP targeting needed |
| **Firewall** | Ensure router allows UDP broadcast traffic |

---

## F1 25 Game Settings

Configure telemetry in the game:

1. **Main Menu** → **Settings** → **Telemetry Settings**
2. Set **UDP Telemetry** → **On**
3. Set **UDP Broadcast** → **On**
4. Set **UDP Port** → **20777** (or custom)
5. Set **UDP Send Rate** → **20Hz** or **60Hz**
6. Set **UDP Format** → **2025**

> **Tip**: Use 60Hz for maximum data resolution. Use 20Hz if experiencing packet loss.

---

## Landscape Mode Configuration

For tablet dashboard mode, add to your `MainActivity.kt` or use Flutter's orientation lock:

```dart
// In your main.dart or dashboard screen:
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Force landscape orientation for tablet dashboard
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  
  // Keep screen on during telemetry session
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  
  runApp(MyApp());
}
```

---

## Keeping Screen Awake

Add the `wakelock_plus` package:

```yaml
# pubspec.yaml
dependencies:
  wakelock_plus: ^1.2.0
```

```dart
import 'package:wakelock_plus/wakelock_plus.dart';

// When starting telemetry session:
await WakelockPlus.enable();

// When stopping:
await WakelockPlus.disable();
```

---

## Troubleshooting

| Issue | Solution |
|-------|----------|
| **No packets received** | Verify same WiFi network; check F1 telemetry is ON |
| **Connection drops** | Check WiFi stability; reduce send rate to 20Hz |
| **Emulator not working** | UDP often fails in emulators; test on real device |
| **Port already in use** | Change port in both game and app settings |
| **Firewall blocking** | Allow UDP port 20777 in router/firewall |

---

## Threading Model

```
┌─────────────────────────────────────────────────────────┐
│                     Main Isolate                         │
├─────────────────────────────────────────────────────────┤
│                                                          │
│  ┌──────────────────┐    ┌──────────────────────────┐  │
│  │  Dart Event Loop │    │     Flutter UI Thread     │  │
│  │                  │    │                           │  │
│  │  ┌────────────┐  │    │  ┌─────────────────────┐ │  │
│  │  │ Socket.    │──┼────┼──│ StreamBuilder       │ │  │
│  │  │ listen()   │  │    │  │ (packetStream)      │ │  │
│  │  └────────────┘  │    │  └─────────────────────┘ │  │
│  │        │         │    │            │             │  │
│  │        ▼         │    │            ▼             │  │
│  │  ┌────────────┐  │    │  ┌─────────────────────┐ │  │
│  │  │ Async      │  │    │  │ Widget.build()      │ │  │
│  │  │ Callback   │  │    │  │ (60 FPS)            │ │  │
│  │  └────────────┘  │    │  └─────────────────────┘ │  │
│  └──────────────────┘    └──────────────────────────┘  │
│                                                          │
│  ✓ Non-blocking: Socket events process between frames   │
│  ✓ No UI jank: Callback completes in microseconds       │
└─────────────────────────────────────────────────────────┘
```

**Key Points:**
- `RawDatagramSocket.listen()` uses async callbacks, not threads
- Callbacks execute on Dart's event loop between UI frames
- UI thread is never blocked; callbacks typically < 100μs
- For heavy parsing, use `Isolate.spawn()` (not needed for raw forwarding)
