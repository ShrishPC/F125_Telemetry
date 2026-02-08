// =============================================================================
// F1 25 Telemetry Listener - Usage Example
// =============================================================================
//
// This file demonstrates how to use the TelemetryListener in a Flutter app.
// It shows basic setup, stream subscriptions, and integration patterns.
//
// =============================================================================

import 'dart:async';
import 'lib/telemetry_listener.dart';

/// Example demonstrating TelemetryListener usage.
///
/// This would typically be integrated into a StatefulWidget or a
/// state management solution like Riverpod or Bloc.
class TelemetryService {
  final TelemetryListener _listener;

  // Stream subscriptions for cleanup
  StreamSubscription? _packetSubscription;
  StreamSubscription? _statsSubscription;
  StreamSubscription? _connectionSubscription;
  StreamSubscription? _errorSubscription;

  // Callbacks for UI updates (replace with your state management)
  void Function(TelemetryPacket)? onPacketReceived;
  void Function(TelemetryStats)? onStatsUpdated;
  void Function(ConnectionState)? onConnectionChanged;
  void Function(String)? onError;

  TelemetryService({TelemetryConfig? config})
      : _listener = TelemetryListener(
          config: config ?? TelemetryConfig.defaultConfig(),
        );

  /// Initialize the service and start listening.
  Future<void> initialize() async {
    // Subscribe to packet stream
    _packetSubscription = _listener.packetStream.listen((packet) {
      _handlePacket(packet);
    });

    // Subscribe to stats stream (updates every second)
    _statsSubscription = _listener.statsStream.listen((stats) {
      onStatsUpdated?.call(stats);
    });

    // Subscribe to connection state changes
    _connectionSubscription = _listener.connectionStateStream.listen((state) {
      onConnectionChanged?.call(state);
    });

    // Subscribe to errors
    _errorSubscription = _listener.errorStream.listen((error) {
      onError?.call(error);
    });

    // Start the listener
    await _listener.start();
  }

  /// Handle incoming telemetry packets.
  void _handlePacket(TelemetryPacket packet) {
    // Route packet based on type for processing
    switch (packet.packetId) {
      case 0: // Motion Data
        _processMotionData(packet);
        break;
      case 1: // Session Data
        _processSessionData(packet);
        break;
      case 2: // Lap Data
        _processLapData(packet);
        break;
      case 6: // Car Telemetry (most important for live display)
        _processCarTelemetry(packet);
        break;
      case 7: // Car Status
        _processCarStatus(packet);
        break;
      case 10: // Car Damage
        _processCarDamage(packet);
        break;
      default:
        // Other packet types can be processed as needed
        break;
    }

    // Notify listener
    onPacketReceived?.call(packet);
  }

  void _processMotionData(TelemetryPacket packet) {
    // Parse motion data: car position, velocity, G-forces
    // Typically ~1349 bytes with data for all 22 cars
  }

  void _processSessionData(TelemetryPacket packet) {
    // Parse session info: track, weather, session type
  }

  void _processLapData(TelemetryPacket packet) {
    // Parse lap data: lap times, positions, pit status
  }

  void _processCarTelemetry(TelemetryPacket packet) {
    // Parse car telemetry: speed, throttle, brake, gear, RPM
    // This is the primary packet for real-time dashboard display
    //
    // Example structure (player car data starts after header + car index offset):
    // - Speed: float (bytes 0-3 of car data)
    // - Throttle: float 0.0-1.0 (bytes 4-7)
    // - Steer: float -1.0 to 1.0 (bytes 8-11)
    // - Brake: float 0.0-1.0 (bytes 12-15)
    // - Clutch: uint8 0-100 (byte 16)
    // - Gear: int8 -1 to 8 (byte 17)
    // - Engine RPM: uint16 (bytes 18-19)
    // - DRS: uint8 (byte 20)
    // - Rev lights: uint8 0-100 (byte 21)
    // ... and more
  }

  void _processCarStatus(TelemetryPacket packet) {
    // Parse car status: fuel, tyres, ERS, DRS
  }

  void _processCarDamage(TelemetryPacket packet) {
    // Parse damage: tyre wear, wing damage, engine wear
  }

  /// Update the listener configuration.
  Future<void> updateConfig(int port) async {
    await _listener.updateConfig(
      TelemetryConfig.defaultConfig(port: port),
    );
  }

  /// Restart the connection (useful for recovery).
  Future<void> restart() async {
    await _listener.restart();
  }

  /// Stop and clean up all resources.
  Future<void> dispose() async {
    await _packetSubscription?.cancel();
    await _statsSubscription?.cancel();
    await _connectionSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _listener.dispose();
  }
}

// =============================================================================
// FLUTTER WIDGET INTEGRATION EXAMPLE
// =============================================================================
//
// Here's how you might integrate this with a StatefulWidget:
//
// class TelemetryDashboard extends StatefulWidget {
//   @override
//   State<TelemetryDashboard> createState() => _TelemetryDashboardState();
// }
//
// class _TelemetryDashboardState extends State<TelemetryDashboard> {
//   late TelemetryService _service;
//   TelemetryStats? _stats;
//   ConnectionState _connectionState = ConnectionState.disconnected;
//   int _currentSpeed = 0;
//   int _currentGear = 0;
//
//   @override
//   void initState() {
//     super.initState();
//     _service = TelemetryService();
//     _service.onStatsUpdated = (stats) => setState(() => _stats = stats);
//     _service.onConnectionChanged = (state) => setState(() => _connectionState = state);
//     _service.onPacketReceived = (packet) {
//       if (packet.packetId == 6) {
//         // Parse car telemetry and update UI
//         setState(() {
//           _currentSpeed = _parseSpeed(packet);
//           _currentGear = _parseGear(packet);
//         });
//       }
//     };
//     _service.initialize();
//   }
//
//   @override
//   void dispose() {
//     _service.dispose();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     return Column(
//       children: [
//         Text('Connection: $_connectionState'),
//         Text('Speed: $_currentSpeed km/h'),
//         Text('Gear: $_currentGear'),
//         if (_stats != null)
//           Text('${_stats!.packetsPerSecond.toStringAsFixed(1)} pps'),
//       ],
//     );
//   }
// }
//
// =============================================================================
