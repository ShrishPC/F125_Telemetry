// =============================================================================
// F1 25 Telemetry Application - Main Entry Point
// =============================================================================
//
// This file wires together all telemetry components:
// - TelemetryListener: UDP packet reception
// - F1PacketParser: Binary data parsing
// - TelemetryNotifier: Reactive state for UI
// - LiveDashboard: Real-time visualization
// - LapStore: Persistent lap storage
// - AnalysisScreen: Post-session analysis
//
// =============================================================================

import 'dart:async';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import 'telemetry_listener.dart';
import 'f1_packet_parser.dart';
import 'live_dashboard.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Lock to landscape for tablet dashboard
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Immersive mode
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(const F1TelemetryApp());
}

// =============================================================================
// APP ROOT
// =============================================================================

class F1TelemetryApp extends StatelessWidget {
  const F1TelemetryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'F1 25 Telemetry',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0A0A),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE10600), // F1 Red
          brightness: Brightness.dark,
        ),
        fontFamily: 'monospace',
      ),
      home: const TelemetryHome(),
    );
  }
}

// =============================================================================
// HOME SCREEN - Manages telemetry service lifecycle
// =============================================================================

class TelemetryHome extends StatefulWidget {
  const TelemetryHome({super.key});

  @override
  State<TelemetryHome> createState() => _TelemetryHomeState();
}

class _TelemetryHomeState extends State<TelemetryHome>
    with WidgetsBindingObserver {
  // Services
  late final TelemetryListener _listener;
  late final TelemetryNotifier _telemetry;

  // State
  bool _isConnecting = false;
  String? _errorMessage;
  StreamSubscription<TelemetryPacket>? _packetSubscription;
  StreamSubscription<ConnectionState>? _connectionSubscription;

  // Frame aggregation
  TelemetryFrame _currentFrame = TelemetryFrame.empty();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _listener = TelemetryListener(
      config: TelemetryConfig.defaultConfig(port: 20777),
    );
    _telemetry = TelemetryNotifier();

    _startListening();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _packetSubscription?.cancel();
    _connectionSubscription?.cancel();
    _listener.dispose();
    _telemetry.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pause/resume based on app visibility
    if (state == AppLifecycleState.paused) {
      _listener.stop();
    } else if (state == AppLifecycleState.resumed) {
      _startListening();
    }
  }

  Future<void> _startListening() async {
    setState(() {
      _isConnecting = true;
      _errorMessage = null;
    });

    try {
      await _listener.start();

      // Subscribe to packets
      _packetSubscription = _listener.packetStream.listen(_handlePacket);

      // Subscribe to connection state
      _connectionSubscription = _listener.connectionStateStream.listen((state) {
        _telemetry.isConnected.value = state == ConnectionState.connected;
      });

      // Subscribe to stats for PPS display
      _listener.statsStream.listen((stats) {
        _telemetry.packetsPerSecond.value = stats.packetsPerSecond;
      });

      setState(() => _isConnecting = false);
    } catch (e) {
      setState(() {
        _isConnecting = false;
        _errorMessage = e.toString();
      });
    }
  }

  void _handlePacket(TelemetryPacket packet) {
    try {
      final header = F1PacketParser.parseHeader(packet.data);

      switch (header.packetId) {
        case PacketId.carTelemetry:
          final data = F1PacketParser.parseCarTelemetry(
            packet.data,
            header.playerCarIndex,
            packetFormat: header.packetFormat,
          );
          if (data != null) {
            _currentFrame = F1PacketParser.buildFrame(
              header: header,
              carTelemetry: data,
              previous: _currentFrame,
            );
            _telemetry.updateFromFrame(_currentFrame);
          }
          break;

        case PacketId.lapData:
          final data = F1PacketParser.parseLapData(
            packet.data,
            header.playerCarIndex,
            packetFormat: header.packetFormat,
          );
          if (data != null) {
            _currentFrame = F1PacketParser.buildFrame(
              header: header,
              lapData: data,
              previous: _currentFrame,
            );
            _telemetry.updateFromFrame(_currentFrame);
          }
          break;

        case PacketId.carStatus:
          final data = F1PacketParser.parseCarStatus(
            packet.data,
            header.playerCarIndex,
            packetFormat: header.packetFormat,
          );
          if (data != null) {
            _currentFrame = F1PacketParser.buildFrame(
              header: header,
              carStatus: data,
              previous: _currentFrame,
            );
            _telemetry.updateFromFrame(_currentFrame);
          }
          break;
      }
    } catch (e) {
      // Ignore parse errors for robustness
      debugPrint('Parse error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isConnecting) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(
                'Starting telemetry listener...',
                style: TextStyle(color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 16),
              Text(
                'Failed to start telemetry',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.grey),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _startListening,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return LiveDashboard(telemetryNotifier: _telemetry);
  }
}
