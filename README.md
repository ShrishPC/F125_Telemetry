# F1 25 Telemetry Dashboard

Real-time telemetry visualization for F1 25 game on Android tablets.

## Quick Start

```bash
cd b:\Project\Telemetry
flutter pub get
flutter run
```

## Project Structure

```
lib/
├── main.dart               # App entry, service wiring
├── telemetry_listener.dart # UDP packet reception
├── f1_packet_parser.dart   # Binary parsing
└── live_dashboard.dart     # Real-time UI
```

## Requirements

- Flutter 3.0+
- Android tablet on same WiFi as F1 game
- F1 25 with UDP Telemetry enabled (port 20777)

## F1 Game Setup

1. **Settings → Telemetry Settings**
2. UDP Telemetry: **On**
3. UDP Broadcast Mode: **On**
4. UDP Port: **20777**
5. UDP Format: **2024** or **2025**
