// =============================================================================
// F1 25 UDP Telemetry Listener for Flutter/Android
// =============================================================================
//
// A production-ready UDP telemetry receiver for Codemasters F1 25 game data.
// Designed for Android tablets running in landscape mode with real-time
// telemetry visualization.
//
// THREADING / ASYNC BEHAVIOR:
// ----------------------------
// 1. RawDatagramSocket operates asynchronously using Dart's event loop.
//    Incoming packets trigger RawSocketEvent.read events which are processed
//    in the main isolate's event queue.
//
// 2. All socket operations are non-blocking. The listen() callback is invoked
//    asynchronously when data arrives without blocking the UI thread.
//
// 3. For heavy packet parsing (future enhancement), use Isolate.spawn() to
//    offload work. This implementation keeps parsing lightweight enough
//    for main isolate execution at 60Hz.
//
// 4. StreamController<T>.broadcast() allows multiple listeners to subscribe
//    to packet/stats/error streams without buffering overhead.
//
// ANDROID PERMISSIONS REQUIRED:
// -----------------------------
// Add to AndroidManifest.xml:
//
//   <uses-permission android:name="android.permission.INTERNET" />
//   <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
//   <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
//
// For background reception (when app is minimized):
//   <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
//   <uses-permission android:name="android.permission.WAKE_LOCK" />
//
// NETWORKING CONSTRAINTS:
// -----------------------
// - Tablet MUST be on same WiFi network as F1 game console/PC
// - F1 game must have UDP Telemetry enabled (Settings > Telemetry Settings)
// - Default port is 20777 (configurable in game)
// - Game broadcasts to all devices; no specific IP targeting needed
// - Some routers may block UDP broadcast; check firewall settings
// - Android emulators often have issues with UDP; test on real devices
//
// USAGE:
// ------
//   final listener = TelemetryListener();
//   await listener.start();
//
//   listener.packetStream.listen((packet) {
//     // Process raw telemetry bytes
//     final packetId = packet.data[6]; // F1 packet type
//     print('Received packet type: $packetId, size: ${packet.size}');
//   });
//
//   listener.statsStream.listen((stats) {
//     print('${stats.packetsPerSecond} packets/sec');
//   });
//
//   // When done:
//   await listener.dispose();
//
// =============================================================================

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// =============================================================================
// CONFIGURATION
// =============================================================================

/// Configuration for UDP telemetry reception.
///
/// Allows customization of network binding, buffer sizes, and timeouts.
class TelemetryConfig {
  /// IP address to bind to. Use [InternetAddress.anyIPv4] to listen on all interfaces.
  final InternetAddress address;

  /// UDP port to listen on. Codemasters default is 20777.
  final int port;

  /// Maximum buffer size for incoming packets. F1 packets are typically <1500 bytes.
  final int bufferSize;

  /// Timeout for considering connection lost if no packets received.
  final Duration connectionTimeout;

  /// Whether to enable strict packet validation.
  final bool strictValidation;

  /// Minimum acceptable F1 format year (for header validation).
  final int minFormatYear;

  /// Maximum acceptable F1 format year (for header validation).
  final int maxFormatYear;

  const TelemetryConfig({
    required this.address,
    required this.port,
    this.bufferSize = 2048,
    this.connectionTimeout = const Duration(seconds: 5),
    this.strictValidation = true,
    this.minFormatYear = 2020,
    this.maxFormatYear = 2030,
  });

  /// Default configuration for Codemasters F1 telemetry.
  ///
  /// - Listens on all IPv4 interfaces
  /// - Port 20777 (Codemasters default)
  /// - Strict validation enabled
  factory TelemetryConfig.defaultConfig({
    String? host,
    int? port,
  }) {
    return TelemetryConfig(
      address: host != null ? InternetAddress(host) : InternetAddress.anyIPv4,
      port: port ?? 20777,
    );
  }

  /// Creates a copy with modified fields.
  TelemetryConfig copyWith({
    InternetAddress? address,
    int? port,
    int? bufferSize,
    Duration? connectionTimeout,
    bool? strictValidation,
    int? minFormatYear,
    int? maxFormatYear,
  }) {
    return TelemetryConfig(
      address: address ?? this.address,
      port: port ?? this.port,
      bufferSize: bufferSize ?? this.bufferSize,
      connectionTimeout: connectionTimeout ?? this.connectionTimeout,
      strictValidation: strictValidation ?? this.strictValidation,
      minFormatYear: minFormatYear ?? this.minFormatYear,
      maxFormatYear: maxFormatYear ?? this.maxFormatYear,
    );
  }

  @override
  String toString() =>
      'TelemetryConfig(address: $address, port: $port, strictValidation: $strictValidation)';
}

// =============================================================================
// TELEMETRY PACKET
// =============================================================================

/// Represents a received telemetry packet with metadata.
///
/// Contains the raw binary data as a [Uint8List] along with reception metadata.
/// The data is an immutable copy of the received bytes.
class TelemetryPacket {
  /// Raw packet bytes. Parse using ByteData for structured access.
  final Uint8List data;

  /// Local timestamp when packet was received.
  final DateTime timestamp;

  /// Source IP address of the sender (game console/PC).
  final InternetAddress sourceAddress;

  /// Source UDP port of the sender.
  final int sourcePort;

  /// Size of the packet in bytes.
  final int size;

  const TelemetryPacket({
    required this.data,
    required this.timestamp,
    required this.sourceAddress,
    required this.sourcePort,
    required this.size,
  });

  /// Extract the F1 packet format year from header (bytes 0-1, little-endian).
  int get packetFormat {
    if (data.length < 2) return 0;
    return data[0] | (data[1] << 8);
  }

  /// Extract the game year from header (byte 2).
  int get gameYear {
    if (data.length < 3) return 0;
    return data[2];
  }

  /// Extract the packet ID/type from header (byte 6).
  /// Values: 0=Motion, 1=Session, 2=LapData, 3=Event, 4=Participants,
  ///         5=CarSetups, 6=CarTelemetry, 7=CarStatus, 8=FinalClassification,
  ///         9=LobbyInfo, 10=CarDamage, 11=SessionHistory, 12=TyreSets, 13=MotionEx
  int get packetId {
    if (data.length < 7) return -1;
    return data[6];
  }

  /// Extract the session UID from header (bytes 7-14, little-endian uint64).
  int get sessionUid {
    if (data.length < 15) return 0;
    final byteData = ByteData.sublistView(data, 7, 15);
    return byteData.getUint64(0, Endian.little);
  }

  /// Extract player car index from header (byte 21).
  int get playerCarIndex {
    if (data.length < 22) return 0;
    return data[21];
  }

  /// Get a ByteData view for structured binary parsing.
  ByteData get byteData => ByteData.sublistView(data);

  @override
  String toString() =>
      'TelemetryPacket(id: $packetId, size: $size, from: $sourceAddress:$sourcePort)';
}

// =============================================================================
// TELEMETRY STATISTICS
// =============================================================================

/// Statistics for monitoring telemetry reception health.
///
/// Updated approximately once per second and broadcast via [TelemetryListener.statsStream].
class TelemetryStats {
  /// Total packets successfully received since listener started.
  final int packetsReceived;

  /// Packets that failed to be received (null datagram).
  final int packetsDropped;

  /// Packets rejected due to invalid size or header.
  final int malformedPackets;

  /// Total bytes received since listener started.
  final int bytesReceived;

  /// Timestamp of the most recent valid packet.
  final DateTime? lastPacketTime;

  /// Moving average of packets received per second.
  final double packetsPerSecond;

  /// Whether connection is considered active (packets received recently).
  final bool isConnected;

  /// Duration since last packet was received.
  final Duration? timeSinceLastPacket;

  const TelemetryStats({
    this.packetsReceived = 0,
    this.packetsDropped = 0,
    this.malformedPackets = 0,
    this.bytesReceived = 0,
    this.lastPacketTime,
    this.packetsPerSecond = 0.0,
    this.isConnected = false,
    this.timeSinceLastPacket,
  });

  /// Creates a copy with modified fields.
  TelemetryStats copyWith({
    int? packetsReceived,
    int? packetsDropped,
    int? malformedPackets,
    int? bytesReceived,
    DateTime? lastPacketTime,
    double? packetsPerSecond,
    bool? isConnected,
    Duration? timeSinceLastPacket,
  }) {
    return TelemetryStats(
      packetsReceived: packetsReceived ?? this.packetsReceived,
      packetsDropped: packetsDropped ?? this.packetsDropped,
      malformedPackets: malformedPackets ?? this.malformedPackets,
      bytesReceived: bytesReceived ?? this.bytesReceived,
      lastPacketTime: lastPacketTime ?? this.lastPacketTime,
      packetsPerSecond: packetsPerSecond ?? this.packetsPerSecond,
      isConnected: isConnected ?? this.isConnected,
      timeSinceLastPacket: timeSinceLastPacket ?? this.timeSinceLastPacket,
    );
  }

  /// Format bytes received as human-readable string.
  String get bytesReceivedFormatted {
    if (bytesReceived < 1024) return '$bytesReceived B';
    if (bytesReceived < 1024 * 1024) {
      return '${(bytesReceived / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytesReceived / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  String toString() =>
      'TelemetryStats(pps: ${packetsPerSecond.toStringAsFixed(1)}, '
      'total: $packetsReceived, connected: $isConnected)';
}

// =============================================================================
// CONNECTION STATE
// =============================================================================

/// Represents the current connection state of the telemetry listener.
enum ConnectionState {
  /// Listener is not running.
  disconnected,

  /// Listener is active but no packets received yet.
  waiting,

  /// Listener is active and receiving packets.
  connected,

  /// Listener was receiving but connection appears lost.
  connectionLost,

  /// An error occurred during operation.
  error,
}

// =============================================================================
// TELEMETRY LISTENER
// =============================================================================

/// Service for receiving and managing F1 telemetry UDP packets.
///
/// This class provides:
/// - Configurable UDP socket binding
/// - Packet validation (size and header checks)
/// - Stream-based packet delivery for reactive UI updates
/// - Connection health monitoring
/// - Statistics tracking
///
/// ## Threading Model
///
/// The listener uses Dart's single-threaded event loop with async/await.
/// [RawDatagramSocket] events are processed asynchronously and do NOT block
/// the Flutter UI thread. For very heavy packet parsing, consider using
/// a separate [Isolate].
///
/// ## Example
///
/// ```dart
/// final listener = TelemetryListener(
///   config: TelemetryConfig.defaultConfig(port: 20777),
/// );
///
/// await listener.start();
///
/// listener.packetStream.listen((packet) {
///   // Handle telemetry packet
///   processCarTelemetry(packet);
/// });
///
/// // Later...
/// await listener.dispose();
/// ```
class TelemetryListener {
  // ---------------------------------------------------------------------------
  // Private Fields
  // ---------------------------------------------------------------------------

  RawDatagramSocket? _socket;
  TelemetryConfig _config;

  // Stream controllers for broadcasting to multiple listeners
  final _packetController = StreamController<TelemetryPacket>.broadcast();
  final _statsController = StreamController<TelemetryStats>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _connectionStateController =
      StreamController<ConnectionState>.broadcast();

  // Internal state
  StreamSubscription<RawSocketEvent>? _socketSubscription;
  bool _isListening = false;
  TelemetryStats _stats = const TelemetryStats();
  ConnectionState _connectionState = ConnectionState.disconnected;

  // For calculating packets per second (rolling window)
  Timer? _statsTimer;
  final List<DateTime> _recentPacketTimes = [];
  static const int _rollingWindowSeconds = 3;

  // Packet validation constants
  static const int _minValidPacketSize = 24; // F1 packet header minimum
  static const int _maxValidPacketSize = 2048; // Safety limit
  static const int _maxKnownPacketId = 15; // Allow headroom beyond known types

  // ---------------------------------------------------------------------------
  // Constructor
  // ---------------------------------------------------------------------------

  /// Creates a new telemetry listener with the given configuration.
  ///
  /// If no config is provided, uses [TelemetryConfig.defaultConfig()].
  TelemetryListener({TelemetryConfig? config})
      : _config = config ?? TelemetryConfig.defaultConfig();

  // ---------------------------------------------------------------------------
  // Public Properties
  // ---------------------------------------------------------------------------

  /// Stream of received telemetry packets.
  ///
  /// Subscribe to this stream to receive raw packet data as [TelemetryPacket].
  /// Multiple listeners can subscribe simultaneously.
  Stream<TelemetryPacket> get packetStream => _packetController.stream;

  /// Stream of telemetry reception statistics.
  ///
  /// Updated approximately once per second when the listener is active.
  Stream<TelemetryStats> get statsStream => _statsController.stream;

  /// Stream of error messages.
  ///
  /// Subscribe to receive notifications of socket errors and validation failures.
  Stream<String> get errorStream => _errorController.stream;

  /// Stream of connection state changes.
  ///
  /// Useful for showing connection status indicators in the UI.
  Stream<ConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  /// Whether the listener is currently active/listening.
  bool get isListening => _isListening;

  /// Current configuration.
  TelemetryConfig get config => _config;

  /// Current statistics snapshot.
  TelemetryStats get stats => _stats;

  /// Current connection state.
  ConnectionState get connectionState => _connectionState;

  // ---------------------------------------------------------------------------
  // Public Methods
  // ---------------------------------------------------------------------------

  /// Start listening for telemetry packets.
  ///
  /// Binds a UDP socket to the configured address and port.
  /// Returns immediately; packets will arrive asynchronously via [packetStream].
  ///
  /// Throws [SocketException] if binding fails (e.g., port in use).
  Future<void> start() async {
    if (_isListening) {
      _logError('Listener already running');
      return;
    }

    try {
      // Bind UDP socket to receive broadcast packets
      _socket = await RawDatagramSocket.bind(
        _config.address,
        _config.port,
        reuseAddress: true, // Allow rebinding quickly after restart
        reusePort: true, // Support multiple listeners (debugging)
      );

      _isListening = true;
      _setConnectionState(ConnectionState.waiting);

      // Configure socket for broadcast reception
      _socket!.broadcastEnabled = true;
      _socket!.readEventsEnabled = true;
      _socket!.writeEventsEnabled = false; // Receive-only

      // Subscribe to socket events (non-blocking async)
      _socketSubscription = _socket!.listen(
        _handleSocketEvent,
        onError: _handleSocketError,
        onDone: _handleSocketDone,
        cancelOnError: false,
      );

      // Start periodic statistics update (every second)
      _statsTimer = Timer.periodic(
        const Duration(seconds: 1),
        _updateStats,
      );

      _resetStats();

      _log('✓ Telemetry listener started on ${_config.address.address}:${_config.port}');
    } catch (e, stackTrace) {
      _isListening = false;
      _setConnectionState(ConnectionState.error);
      _logError('Failed to start listener: $e');
      _log('Stack trace: $stackTrace');
      rethrow;
    }
  }

  /// Stop listening for telemetry packets.
  ///
  /// Closes the socket and stops statistics updates. Does nothing if not running.
  Future<void> stop() async {
    if (!_isListening) {
      return;
    }

    _isListening = false;

    // Cancel socket subscription
    await _socketSubscription?.cancel();
    _socketSubscription = null;

    // Close socket
    _socket?.close();
    _socket = null;

    // Cancel stats timer
    _statsTimer?.cancel();
    _statsTimer = null;

    _setConnectionState(ConnectionState.disconnected);

    _log('✓ Telemetry listener stopped');
  }

  /// Restart the listener with the same configuration.
  ///
  /// Useful for recovering from errors or connection issues.
  Future<void> restart() async {
    await stop();
    await Future.delayed(const Duration(milliseconds: 100)); // Brief pause
    await start();
  }

  /// Update configuration and restart if running.
  ///
  /// Gracefully stops the listener, updates config, and restarts if it was running.
  Future<void> updateConfig(TelemetryConfig newConfig) async {
    final wasListening = _isListening;

    if (wasListening) {
      await stop();
    }

    _config = newConfig;

    if (wasListening) {
      await start();
    }
  }

  /// Clean up all resources.
  ///
  /// Stops the listener and closes all stream controllers.
  /// After calling this, the instance cannot be reused.
  Future<void> dispose() async {
    await stop();
    await _packetController.close();
    await _statsController.close();
    await _errorController.close();
    await _connectionStateController.close();
  }

  // ---------------------------------------------------------------------------
  // Private Methods - Socket Event Handling
  // ---------------------------------------------------------------------------

  /// Handle incoming socket events.
  ///
  /// Called asynchronously by the socket when data is available.
  /// This does NOT block the UI thread.
  void _handleSocketEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      _receivePacket();
    }
  }

  /// Receive and process a UDP packet.
  ///
  /// Validates the packet and broadcasts it to listeners if valid.
  void _receivePacket() {
    final datagram = _socket?.receive();

    // No data available (shouldn't happen on READ event, but defensive)
    if (datagram == null) {
      _stats = _stats.copyWith(
        packetsDropped: _stats.packetsDropped + 1,
      );
      return;
    }

    final now = DateTime.now();
    final data = datagram.data;

    // Validate packet size
    if (!_isValidPacketSize(data.length)) {
      _stats = _stats.copyWith(
        malformedPackets: _stats.malformedPackets + 1,
      );
      if (_config.strictValidation) {
        _logError(
          'Invalid packet size: ${data.length} bytes '
          '(expected $_minValidPacketSize-$_maxValidPacketSize)',
        );
      }
      return;
    }

    // Validate F1 packet header
    if (_config.strictValidation && !_hasValidHeader(data)) {
      _stats = _stats.copyWith(
        malformedPackets: _stats.malformedPackets + 1,
      );
      return;
    }

    // Create immutable packet with data copy
    // Using Uint8List.fromList() ensures the data won't be mutated
    final packet = TelemetryPacket(
      data: Uint8List.fromList(data),
      timestamp: now,
      sourceAddress: datagram.address,
      sourcePort: datagram.port,
      size: data.length,
    );

    // Update statistics
    _recentPacketTimes.add(now);
    _stats = _stats.copyWith(
      packetsReceived: _stats.packetsReceived + 1,
      bytesReceived: _stats.bytesReceived + data.length,
      lastPacketTime: now,
      isConnected: true,
    );

    // Update connection state if needed
    if (_connectionState != ConnectionState.connected) {
      _setConnectionState(ConnectionState.connected);
    }

    // Broadcast to listeners (non-blocking)
    if (!_packetController.isClosed) {
      _packetController.add(packet);
    }
  }

  // ---------------------------------------------------------------------------
  // Private Methods - Validation
  // ---------------------------------------------------------------------------

  /// Validate packet size is within expected bounds for F1 telemetry.
  bool _isValidPacketSize(int size) {
    return size >= _minValidPacketSize && size <= _maxValidPacketSize;
  }

  /// Validate F1 packet header structure.
  ///
  /// Checks:
  /// - Format year is within reasonable range (2020-2030)
  /// - Packet ID is within known range (0-15)
  bool _hasValidHeader(Uint8List data) {
    if (data.length < 7) return false;

    // Bytes 0-1: Packet format (year, little-endian uint16)
    // F1 25 = 2025 (0x07E9), F1 24 = 2024 (0x07E8)
    final packetFormat = data[0] | (data[1] << 8);

    // Byte 6: Packet ID (type identifier)
    final packetId = data[6];

    // Validate format year is reasonable
    if (packetFormat < _config.minFormatYear ||
        packetFormat > _config.maxFormatYear) {
      _logError(
          'Invalid format year: $packetFormat (expected ${_config.minFormatYear}-${_config.maxFormatYear})');
      return false;
    }

    // Validate packet ID is in known range
    if (packetId > _maxKnownPacketId) {
      _logError('Unknown packet ID: $packetId (max known: $_maxKnownPacketId)');
      return false;
    }

    return true;
  }

  // ---------------------------------------------------------------------------
  // Private Methods - Statistics
  // ---------------------------------------------------------------------------

  /// Update statistics (called every second by timer).
  void _updateStats(Timer timer) {
    final now = DateTime.now();

    // Calculate packets per second from rolling window
    final windowStart =
        now.subtract(Duration(seconds: _rollingWindowSeconds));
    _recentPacketTimes.removeWhere((time) => time.isBefore(windowStart));

    final pps = _recentPacketTimes.length / _rollingWindowSeconds;

    // Check connection status
    final timeSinceLastPacket = _stats.lastPacketTime != null
        ? now.difference(_stats.lastPacketTime!)
        : null;

    final isConnected = timeSinceLastPacket != null &&
        timeSinceLastPacket < _config.connectionTimeout;

    // Update connection state if lost
    if (!isConnected &&
        _connectionState == ConnectionState.connected) {
      _setConnectionState(ConnectionState.connectionLost);
    }

    _stats = _stats.copyWith(
      packetsPerSecond: pps,
      isConnected: isConnected,
      timeSinceLastPacket: timeSinceLastPacket,
    );

    // Broadcast stats update
    if (!_statsController.isClosed) {
      _statsController.add(_stats);
    }
  }

  /// Reset statistics counters.
  void _resetStats() {
    _stats = const TelemetryStats();
    _recentPacketTimes.clear();
  }

  // ---------------------------------------------------------------------------
  // Private Methods - Error Handling
  // ---------------------------------------------------------------------------

  /// Handle socket errors.
  void _handleSocketError(dynamic error, StackTrace stackTrace) {
    _logError('Socket error: $error');
    _log('Stack trace: $stackTrace');
    _setConnectionState(ConnectionState.error);
  }

  /// Handle unexpected socket close.
  void _handleSocketDone() {
    _logError('Socket closed unexpectedly');
    _isListening = false;
    _setConnectionState(ConnectionState.disconnected);
  }

  // ---------------------------------------------------------------------------
  // Private Methods - Utilities
  // ---------------------------------------------------------------------------

  /// Update connection state and broadcast change.
  void _setConnectionState(ConnectionState state) {
    if (_connectionState != state) {
      _connectionState = state;
      if (!_connectionStateController.isClosed) {
        _connectionStateController.add(state);
      }
    }
  }

  /// Log informational message.
  void _log(String message) {
    // ignore: avoid_print
    print('[TelemetryListener] $message');
  }

  /// Log error message and broadcast to error stream.
  void _logError(String message) {
    // ignore: avoid_print
    print('[TelemetryListener] ⚠ $message');
    if (!_errorController.isClosed) {
      _errorController.add(message);
    }
  }
}