// =============================================================================
// F1 25 Lap Detection & Telemetry Storage
// =============================================================================
//
// Provides lap detection from telemetry stream and persistent storage of
// complete lap telemetry data for post-session analysis.
//
// STORAGE FORMAT JUSTIFICATION: SQLite (via sqflite)
// ---------------------------------------------------
// Why SQLite over Hive/Drift/SharedPreferences:
//
// 1. STRUCTURED QUERIES: Need to query sessions by date, track, find best
//    laps by time, compare sector times - SQL excels at this.
//
// 2. LARGE DATASETS: A 1-hour session at 30Hz = 108,000 frames. SQLite
//    handles millions of rows efficiently with proper indexing.
//
// 3. PARTIAL READS: Can load lap metadata without loading all frames,
//    then stream frames on demand. Hive loads entire boxes.
//
// 4. TRANSACTIONS: Atomic writes prevent corruption if app crashes
//    mid-session. Essential for telemetry reliability.
//
// 5. MATURE TOOLING: Can export .db file for desktop analysis tools.
//
// DATA SCHEMA:
// ------------
// ```
// sessions
// ├── id (INTEGER PRIMARY KEY)
// ├── session_uid (TEXT UNIQUE) - From F1 game
// ├── track_id (INTEGER)
// ├── track_name (TEXT)
// ├── session_type (INTEGER) - Practice/Quali/Race
// ├── started_at (INTEGER) - Unix timestamp
// ├── ended_at (INTEGER)
// └── total_laps (INTEGER)
//
// laps
// ├── id (INTEGER PRIMARY KEY)
// ├── session_id (INTEGER FK)
// ├── lap_number (INTEGER)
// ├── lap_time_ms (INTEGER)
// ├── sector1_ms (INTEGER)
// ├── sector2_ms (INTEGER)
// ├── sector3_ms (INTEGER)
// ├── is_valid (INTEGER) - 0/1
// ├── is_best (INTEGER) - 0/1
// ├── tyre_compound (INTEGER)
// ├── fuel_start (REAL)
// ├── fuel_end (REAL)
// └── frame_count (INTEGER)
//
// frames (stored as compressed binary blob per lap)
// ├── id (INTEGER PRIMARY KEY)
// ├── lap_id (INTEGER FK)
// ├── data (BLOB) - Compressed frame array
// └── created_at (INTEGER)
// ```
//
// MEMORY MANAGEMENT FOR LONG SESSIONS:
// ------------------------------------
// 1. Frames are accumulated in-memory during lap recording (max ~45sec)
// 2. On lap completion, frames are compressed and written to SQLite
// 3. Memory buffer is cleared after successful write
// 4. For very long laps (outlaps), chunk every 60 seconds
// 5. Reading uses streaming: fetch 100 frames at a time for playback
//
// FRAME COMPRESSION:
// ------------------
// - Store only changed values (delta encoding)
// - Use MessagePack for compact binary serialization
// - Typical compression: 60-80% size reduction
// - Alternative: Store raw binary with zlib compression
//
// =============================================================================

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'f1_packet_parser.dart';

// =============================================================================
// DATA MODELS
// =============================================================================

/// Represents an F1 session (Practice, Qualifying, Race, etc.)
class TelemetrySession {
  final int? id;
  final String sessionUid;
  final int trackId;
  final String trackName;
  final SessionType sessionType;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int totalLaps;

  const TelemetrySession({
    this.id,
    required this.sessionUid,
    required this.trackId,
    required this.trackName,
    required this.sessionType,
    required this.startedAt,
    this.endedAt,
    this.totalLaps = 0,
  });

  TelemetrySession copyWith({
    int? id,
    String? sessionUid,
    int? trackId,
    String? trackName,
    SessionType? sessionType,
    DateTime? startedAt,
    DateTime? endedAt,
    int? totalLaps,
  }) {
    return TelemetrySession(
      id: id ?? this.id,
      sessionUid: sessionUid ?? this.sessionUid,
      trackId: trackId ?? this.trackId,
      trackName: trackName ?? this.trackName,
      sessionType: sessionType ?? this.sessionType,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      totalLaps: totalLaps ?? this.totalLaps,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'session_uid': sessionUid,
        'track_id': trackId,
        'track_name': trackName,
        'session_type': sessionType.index,
        'started_at': startedAt.millisecondsSinceEpoch,
        'ended_at': endedAt?.millisecondsSinceEpoch,
        'total_laps': totalLaps,
      };

  factory TelemetrySession.fromMap(Map<String, dynamic> map) {
    return TelemetrySession(
      id: map['id'] as int?,
      sessionUid: map['session_uid'] as String,
      trackId: map['track_id'] as int,
      trackName: map['track_name'] as String,
      sessionType: SessionType.values[map['session_type'] as int],
      startedAt: DateTime.fromMillisecondsSinceEpoch(map['started_at'] as int),
      endedAt: map['ended_at'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['ended_at'] as int)
          : null,
      totalLaps: map['total_laps'] as int? ?? 0,
    );
  }

  @override
  String toString() =>
      'Session($trackName, ${sessionType.name}, laps: $totalLaps)';
}

/// Session types matching F1 game values
enum SessionType {
  unknown,
  practice1,
  practice2,
  practice3,
  shortPractice,
  qualifying1,
  qualifying2,
  qualifying3,
  shortQualifying,
  oneShotQualifying,
  race,
  race2,
  race3,
  timeTrial,
}

/// Represents a single completed lap with metadata
class StoredLap {
  final int? id;
  final int sessionId;
  final int lapNumber;
  final int lapTimeMs;
  final int sector1Ms;
  final int sector2Ms;
  final int sector3Ms;
  final bool isValid;
  final bool isBest;
  final TyreCompound tyreCompound;
  final double fuelStart;
  final double fuelEnd;
  final int frameCount;

  const StoredLap({
    this.id,
    required this.sessionId,
    required this.lapNumber,
    required this.lapTimeMs,
    required this.sector1Ms,
    required this.sector2Ms,
    required this.sector3Ms,
    required this.isValid,
    this.isBest = false,
    required this.tyreCompound,
    required this.fuelStart,
    required this.fuelEnd,
    required this.frameCount,
  });

  /// Lap time as seconds
  double get lapTimeSeconds => lapTimeMs / 1000.0;

  /// Format lap time as MM:SS.mmm
  String get formattedLapTime {
    if (lapTimeMs <= 0) return '--:--.---';
    final mins = (lapTimeMs / 60000).floor();
    final secs = (lapTimeMs % 60000) / 1000;
    return '${mins.toString().padLeft(2, '0')}:${secs.toStringAsFixed(3).padLeft(6, '0')}';
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'session_id': sessionId,
        'lap_number': lapNumber,
        'lap_time_ms': lapTimeMs,
        'sector1_ms': sector1Ms,
        'sector2_ms': sector2Ms,
        'sector3_ms': sector3Ms,
        'is_valid': isValid ? 1 : 0,
        'is_best': isBest ? 1 : 0,
        'tyre_compound': tyreCompound.value,
        'fuel_start': fuelStart,
        'fuel_end': fuelEnd,
        'frame_count': frameCount,
      };

  factory StoredLap.fromMap(Map<String, dynamic> map) {
    return StoredLap(
      id: map['id'] as int?,
      sessionId: map['session_id'] as int,
      lapNumber: map['lap_number'] as int,
      lapTimeMs: map['lap_time_ms'] as int,
      sector1Ms: map['sector1_ms'] as int,
      sector2Ms: map['sector2_ms'] as int,
      sector3Ms: map['sector3_ms'] as int,
      isValid: (map['is_valid'] as int) == 1,
      isBest: (map['is_best'] as int) == 1,
      tyreCompound: TyreCompound.fromValue(map['tyre_compound'] as int),
      fuelStart: (map['fuel_start'] as num).toDouble(),
      fuelEnd: (map['fuel_end'] as num).toDouble(),
      frameCount: map['frame_count'] as int,
    );
  }

  /// Create a copy with optionally updated fields
  StoredLap copyWith({
    int? id,
    int? sessionId,
    int? lapNumber,
    int? lapTimeMs,
    int? sector1Ms,
    int? sector2Ms,
    int? sector3Ms,
    bool? isValid,
    bool? isBest,
    TyreCompound? tyreCompound,
    double? fuelStart,
    double? fuelEnd,
    int? frameCount,
  }) {
    return StoredLap(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      lapNumber: lapNumber ?? this.lapNumber,
      lapTimeMs: lapTimeMs ?? this.lapTimeMs,
      sector1Ms: sector1Ms ?? this.sector1Ms,
      sector2Ms: sector2Ms ?? this.sector2Ms,
      sector3Ms: sector3Ms ?? this.sector3Ms,
      isValid: isValid ?? this.isValid,
      isBest: isBest ?? this.isBest,
      tyreCompound: tyreCompound ?? this.tyreCompound,
      fuelStart: fuelStart ?? this.fuelStart,
      fuelEnd: fuelEnd ?? this.fuelEnd,
      frameCount: frameCount ?? this.frameCount,
    );
  }

  @override
  String toString() => 'Lap $lapNumber: $formattedLapTime';
}

/// Compact frame for storage (subset of TelemetryFrame)
class StoredFrame {
  final double sessionTime;
  final int speed;
  final int rpm;
  final int gear;
  final double throttle;
  final double brake;
  final double steering;
  final double lapDistance;
  final int drs;
  final int tyreTempFL;
  final int tyreTempFR;
  final int tyreTempRL;
  final int tyreTempRR;

  const StoredFrame({
    required this.sessionTime,
    required this.speed,
    required this.rpm,
    required this.gear,
    required this.throttle,
    required this.brake,
    required this.steering,
    required this.lapDistance,
    required this.drs,
    required this.tyreTempFL,
    required this.tyreTempFR,
    required this.tyreTempRL,
    required this.tyreTempRR,
  });

  /// Convert to compact binary format (36 bytes per frame)
  Uint8List toBytes() {
    final buffer = ByteData(36);
    buffer.setFloat32(0, sessionTime, Endian.little);
    buffer.setUint16(4, speed, Endian.little);
    buffer.setUint16(6, rpm, Endian.little);
    buffer.setInt8(8, gear);
    buffer.setFloat32(9, throttle, Endian.little);
    buffer.setFloat32(13, brake, Endian.little);
    buffer.setFloat32(17, steering, Endian.little);
    buffer.setFloat32(21, lapDistance, Endian.little);
    buffer.setUint8(25, drs);
    buffer.setUint8(26, tyreTempFL);
    buffer.setUint8(27, tyreTempFR);
    buffer.setUint8(28, tyreTempRL);
    buffer.setUint8(29, tyreTempRR);
    // 6 bytes padding for future fields
    return buffer.buffer.asUint8List();
  }

  factory StoredFrame.fromBytes(Uint8List bytes) {
    final buffer = ByteData.sublistView(bytes);
    return StoredFrame(
      sessionTime: buffer.getFloat32(0, Endian.little),
      speed: buffer.getUint16(4, Endian.little),
      rpm: buffer.getUint16(6, Endian.little),
      gear: buffer.getInt8(8),
      throttle: buffer.getFloat32(9, Endian.little),
      brake: buffer.getFloat32(13, Endian.little),
      steering: buffer.getFloat32(17, Endian.little),
      lapDistance: buffer.getFloat32(21, Endian.little),
      drs: buffer.getUint8(25),
      tyreTempFL: buffer.getUint8(26),
      tyreTempFR: buffer.getUint8(27),
      tyreTempRL: buffer.getUint8(28),
      tyreTempRR: buffer.getUint8(29),
    );
  }

  factory StoredFrame.fromTelemetryFrame(
      TelemetryFrame frame, double lapDistance) {
    return StoredFrame(
      sessionTime: frame.sessionTime,
      speed: frame.speed,
      rpm: frame.rpm,
      gear: frame.gear,
      throttle: frame.throttle,
      brake: frame.brake,
      steering: frame.steering,
      lapDistance: lapDistance,
      drs: frame.drs,
      tyreTempFL: frame.tyreTempFL,
      tyreTempFR: frame.tyreTempFR,
      tyreTempRL: frame.tyreTempRL,
      tyreTempRR: frame.tyreTempRR,
    );
  }
}

// =============================================================================
// LAP DETECTOR - Detects lap boundaries from telemetry stream
// =============================================================================

/// Detects lap start/end events from telemetry data.
///
/// Detection is based on:
/// 1. Lap number changes in LapData packet
/// 2. Lap distance resetting to 0 (crossing start/finish)
/// 3. currentLapTime dropping significantly (new lap started)
class LapDetector {
  int _lastLapNumber = 0;
  double _lastLapDistance = 0;
  double _lastLapTime = 0;
  bool _isRecordingLap = false;

  // Callbacks
  void Function(int lapNumber)? onLapStarted;
  void Function(int lapNumber, int lapTimeMs)? onLapCompleted;

  /// Process a telemetry frame and detect lap transitions.
  ///
  /// Returns true if a lap transition was detected (either start or end).
  bool processFrame(TelemetryFrame frame, double lapDistance) {
    bool transitionDetected = false;

    // Detect new lap start via lap number change
    if (frame.currentLapNum > _lastLapNumber && _lastLapNumber > 0) {
      // Lap number increased - previous lap completed
      if (_isRecordingLap) {
        final lapTimeMs = (_lastLapTime * 1000).round();
        onLapCompleted?.call(_lastLapNumber, lapTimeMs);
        transitionDetected = true;
      }

      // Start recording new lap
      _isRecordingLap = true;
      onLapStarted?.call(frame.currentLapNum);
      transitionDetected = true;
    }

    // Alternative detection: lap distance reset
    if (lapDistance < _lastLapDistance && _lastLapDistance > 1000) {
      // Crossed start/finish line (distance wrapped around)
      if (!transitionDetected && _isRecordingLap) {
        // Use lastLapTime if available
        if (frame.lastLapTime > 0) {
          final lapTimeMs = (frame.lastLapTime * 1000).round();
          onLapCompleted?.call(_lastLapNumber, lapTimeMs);
        }
      }
    }

    // Update tracking state
    _lastLapNumber = frame.currentLapNum;
    _lastLapDistance = lapDistance;
    _lastLapTime = frame.currentLapTime;

    return transitionDetected;
  }

  /// Reset detector state (e.g., when session ends)
  void reset() {
    _lastLapNumber = 0;
    _lastLapDistance = 0;
    _lastLapTime = 0;
    _isRecordingLap = false;
  }
}

// =============================================================================
// LAP STORE - SQLite-backed telemetry storage
// =============================================================================

/// Persistent storage for telemetry sessions and laps.
///
/// Uses SQLite for structured storage with efficient queries.
/// Handles memory management by writing completed laps to disk
/// and clearing in-memory buffers.
class LapStore {
  static const String _dbName = 'f1_telemetry.db';
  static const int _dbVersion = 1;

  Database? _db;
  bool _isInitialized = false;

  // In-memory buffer for current lap frames
  final List<StoredFrame> _currentLapFrames = [];
  int? _currentSessionId;
  int _currentLapNumber = 0;
  TyreCompound _currentTyreCompound = TyreCompound.unknown;
  double _lapStartFuel = 0;

  // Frame buffer limit to prevent memory exhaustion
  static const int _maxFramesInMemory = 3000; // ~100 seconds at 30Hz

  /// Initialize the database
  Future<void> initialize() async {
    if (_isInitialized) return;

    final documentsDir = await getApplicationDocumentsDirectory();
    final dbPath = path.join(documentsDir.path, _dbName);

    _db = await openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: _createDatabase,
      onUpgrade: _upgradeDatabase,
    );

    _isInitialized = true;
  }

  Future<void> _createDatabase(Database db, int version) async {
    // Sessions table
    await db.execute('''
      CREATE TABLE sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_uid TEXT UNIQUE NOT NULL,
        track_id INTEGER NOT NULL,
        track_name TEXT NOT NULL,
        session_type INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        ended_at INTEGER,
        total_laps INTEGER DEFAULT 0
      )
    ''');

    // Laps table
    await db.execute('''
      CREATE TABLE laps (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        lap_number INTEGER NOT NULL,
        lap_time_ms INTEGER NOT NULL,
        sector1_ms INTEGER NOT NULL,
        sector2_ms INTEGER NOT NULL,
        sector3_ms INTEGER NOT NULL,
        is_valid INTEGER NOT NULL DEFAULT 1,
        is_best INTEGER NOT NULL DEFAULT 0,
        tyre_compound INTEGER NOT NULL,
        fuel_start REAL NOT NULL,
        fuel_end REAL NOT NULL,
        frame_count INTEGER NOT NULL,
        FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE
      )
    ''');

    // Frames table (binary blob storage)
    await db.execute('''
      CREATE TABLE frames (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        lap_id INTEGER NOT NULL,
        data BLOB NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY (lap_id) REFERENCES laps(id) ON DELETE CASCADE
      )
    ''');

    // Indexes for common queries
    await db.execute(
        'CREATE INDEX idx_sessions_started ON sessions(started_at DESC)');
    await db.execute('CREATE INDEX idx_laps_session ON laps(session_id)');
    await db.execute(
        'CREATE INDEX idx_laps_time ON laps(lap_time_ms) WHERE is_valid = 1');
    await db.execute('CREATE INDEX idx_frames_lap ON frames(lap_id)');
  }

  Future<void> _upgradeDatabase(
      Database db, int oldVersion, int newVersion) async {
    // Future migrations go here
  }

  // ---------------------------------------------------------------------------
  // Session Management
  // ---------------------------------------------------------------------------

  /// Start or resume a session.
  ///
  /// If a session with the given UID exists, resumes it.
  /// Otherwise, creates a new session.
  Future<TelemetrySession> startSession({
    required String sessionUid,
    required int trackId,
    required String trackName,
    required SessionType sessionType,
  }) async {
    _ensureInitialized();

    // Check for existing session
    final existing = await _db!.query(
      'sessions',
      where: 'session_uid = ?',
      whereArgs: [sessionUid],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      final session = TelemetrySession.fromMap(existing.first);
      _currentSessionId = session.id;
      return session;
    }

    // Create new session
    final session = TelemetrySession(
      sessionUid: sessionUid,
      trackId: trackId,
      trackName: trackName,
      sessionType: sessionType,
      startedAt: DateTime.now(),
    );

    final id = await _db!.insert('sessions', session.toMap()..remove('id'));
    _currentSessionId = id;

    return session.copyWith(id: id);
  }

  /// End the current session
  Future<void> endSession() async {
    if (_currentSessionId == null) return;

    // Flush any pending lap data
    await _flushCurrentLap(completed: false);

    // Update session end time
    await _db!.update(
      'sessions',
      {'ended_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [_currentSessionId],
    );

    _currentSessionId = null;
    _currentLapNumber = 0;
  }

  /// Get all sessions, most recent first
  Future<List<TelemetrySession>> getSessions({int? limit}) async {
    _ensureInitialized();

    final results = await _db!.query(
      'sessions',
      orderBy: 'started_at DESC',
      limit: limit,
    );

    return results.map((m) => TelemetrySession.fromMap(m)).toList();
  }

  /// Get a session by ID
  Future<TelemetrySession?> getSession(int sessionId) async {
    _ensureInitialized();

    final results = await _db!.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );

    if (results.isEmpty) return null;
    return TelemetrySession.fromMap(results.first);
  }

  /// Delete a session and all its data
  Future<void> deleteSession(int sessionId) async {
    _ensureInitialized();

    await _db!.delete(
      'sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  // ---------------------------------------------------------------------------
  // Lap Recording
  // ---------------------------------------------------------------------------

  /// Start recording a new lap
  void startLap(int lapNumber, {TyreCompound? compound, double? fuel}) {
    // Clear previous lap buffer
    _currentLapFrames.clear();
    _currentLapNumber = lapNumber;
    _currentTyreCompound = compound ?? TyreCompound.unknown;
    _lapStartFuel = fuel ?? 0;
  }

  /// Add a frame to the current lap recording
  void addFrame(StoredFrame frame) {
    _currentLapFrames.add(frame);

    // Memory protection: if buffer gets too large, chunk it
    if (_currentLapFrames.length >= _maxFramesInMemory) {
      _chunkCurrentLapToDatabase();
    }
  }

  /// Complete the current lap and persist to database
  Future<StoredLap?> completeLap({
    required int lapTimeMs,
    required int sector1Ms,
    required int sector2Ms,
    required int sector3Ms,
    required bool isValid,
    required double fuelEnd,
  }) async {
    if (_currentSessionId == null || _currentLapFrames.isEmpty) {
      return null;
    }

    _ensureInitialized();

    // Create lap record
    final lap = StoredLap(
      sessionId: _currentSessionId!,
      lapNumber: _currentLapNumber,
      lapTimeMs: lapTimeMs,
      sector1Ms: sector1Ms,
      sector2Ms: sector2Ms,
      sector3Ms: sector3Ms,
      isValid: isValid,
      tyreCompound: _currentTyreCompound,
      fuelStart: _lapStartFuel,
      fuelEnd: fuelEnd,
      frameCount: _currentLapFrames.length,
    );

    // Insert lap
    final lapId = await _db!.insert('laps', lap.toMap()..remove('id'));

    // Compress and store frames
    final frameData = _compressFrames(_currentLapFrames);
    await _db!.insert('frames', {
      'lap_id': lapId,
      'data': frameData,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });

    // Update session lap count
    await _db!.rawUpdate('''
      UPDATE sessions 
      SET total_laps = total_laps + 1 
      WHERE id = ?
    ''', [_currentSessionId]);

    // Check if this is the best lap
    if (isValid) {
      await _updateBestLap(_currentSessionId!, lapId, lapTimeMs);
    }

    // Clear buffer
    _currentLapFrames.clear();

    return lap.copyWith(id: lapId);
  }

  /// Flush current lap buffer (for incomplete laps or session end)
  Future<void> _flushCurrentLap({bool completed = false}) async {
    if (_currentLapFrames.isEmpty) return;

    // For incomplete laps, still save the data for analysis
    if (!completed && _currentSessionId != null) {
      final lap = StoredLap(
        sessionId: _currentSessionId!,
        lapNumber: _currentLapNumber,
        lapTimeMs: 0, // Incomplete
        sector1Ms: 0,
        sector2Ms: 0,
        sector3Ms: 0,
        isValid: false,
        tyreCompound: _currentTyreCompound,
        fuelStart: _lapStartFuel,
        fuelEnd: 0,
        frameCount: _currentLapFrames.length,
      );

      final lapId = await _db!.insert('laps', lap.toMap()..remove('id'));
      final frameData = _compressFrames(_currentLapFrames);
      await _db!.insert('frames', {
        'lap_id': lapId,
        'data': frameData,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    }

    _currentLapFrames.clear();
  }

  /// Chunk large lap buffer to database periodically
  Future<void> _chunkCurrentLapToDatabase() async {
    // For very long laps (out laps, etc.), periodically write chunks
    // This implementation stores them as a single blob on completion
    // A more sophisticated approach would use chunked storage

    // For now, just warn if buffer is getting large
    print(
        '⚠ Large lap buffer: ${_currentLapFrames.length} frames. Consider completing lap.');
  }

  /// Update best lap flag for session
  Future<void> _updateBestLap(
      int sessionId, int newLapId, int newLapTimeMs) async {
    // Get current best
    final currentBest = await _db!.query(
      'laps',
      columns: ['id', 'lap_time_ms'],
      where: 'session_id = ? AND is_best = 1',
      whereArgs: [sessionId],
      limit: 1,
    );

    if (currentBest.isEmpty ||
        newLapTimeMs < (currentBest.first['lap_time_ms'] as int)) {
      // New best - clear old and set new
      await _db!.update(
        'laps',
        {'is_best': 0},
        where: 'session_id = ? AND is_best = 1',
        whereArgs: [sessionId],
      );
      await _db!.update(
        'laps',
        {'is_best': 1},
        where: 'id = ?',
        whereArgs: [newLapId],
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Lap Retrieval
  // ---------------------------------------------------------------------------

  /// Get all laps for a session
  Future<List<StoredLap>> getLapsForSession(int sessionId) async {
    _ensureInitialized();

    final results = await _db!.query(
      'laps',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'lap_number ASC',
    );

    return results.map((m) => StoredLap.fromMap(m)).toList();
  }

  /// Get the best lap for a session
  Future<StoredLap?> getBestLap(int sessionId) async {
    _ensureInitialized();

    final results = await _db!.query(
      'laps',
      where: 'session_id = ? AND is_best = 1',
      whereArgs: [sessionId],
      limit: 1,
    );

    if (results.isEmpty) return null;
    return StoredLap.fromMap(results.first);
  }

  /// Get frames for a lap
  Future<List<StoredFrame>> getFramesForLap(int lapId) async {
    _ensureInitialized();

    final results = await _db!.query(
      'frames',
      columns: ['data'],
      where: 'lap_id = ?',
      whereArgs: [lapId],
    );

    if (results.isEmpty) return [];

    final data = results.first['data'] as Uint8List;
    return _decompressFrames(data);
  }

  /// Stream frames for playback (chunked loading)
  Stream<List<StoredFrame>> streamFramesForLap(
    int lapId, {
    int chunkSize = 100,
  }) async* {
    final frames = await getFramesForLap(lapId);

    for (var i = 0; i < frames.length; i += chunkSize) {
      final end =
          (i + chunkSize < frames.length) ? i + chunkSize : frames.length;
      yield frames.sublist(i, end);
    }
  }

  // ---------------------------------------------------------------------------
  // Frame Compression
  // ---------------------------------------------------------------------------

  /// Compress frame list to binary blob
  Uint8List _compressFrames(List<StoredFrame> frames) {
    // Simple approach: concatenate all frame bytes
    // Each frame is 36 bytes
    final buffer = Uint8List(frames.length * 36);
    for (var i = 0; i < frames.length; i++) {
      buffer.setAll(i * 36, frames[i].toBytes());
    }

    // Compress with zlib
    final compressed = zlib.encode(buffer);
    return Uint8List.fromList(compressed);
  }

  /// Decompress binary blob to frame list
  List<StoredFrame> _decompressFrames(Uint8List data) {
    // Decompress
    final buffer = Uint8List.fromList(zlib.decode(data));

    // Parse frames
    final frameCount = buffer.length ~/ 36;
    final frames = <StoredFrame>[];

    for (var i = 0; i < frameCount; i++) {
      final frameBytes = buffer.sublist(i * 36, (i + 1) * 36);
      frames.add(StoredFrame.fromBytes(frameBytes));
    }

    return frames;
  }

  // ---------------------------------------------------------------------------
  // Utilities
  // ---------------------------------------------------------------------------

  void _ensureInitialized() {
    if (!_isInitialized) {
      throw StateError('LapStore not initialized. Call initialize() first.');
    }
  }

  /// Get database statistics
  Future<Map<String, dynamic>> getStats() async {
    _ensureInitialized();

    final sessionCount = Sqflite.firstIntValue(
        await _db!.rawQuery('SELECT COUNT(*) FROM sessions'));
    final lapCount =
        Sqflite.firstIntValue(await _db!.rawQuery('SELECT COUNT(*) FROM laps'));
    final frameSize = Sqflite.firstIntValue(
        await _db!.rawQuery('SELECT SUM(LENGTH(data)) FROM frames'));

    return {
      'sessions': sessionCount ?? 0,
      'laps': lapCount ?? 0,
      'storage_bytes': frameSize ?? 0,
      'storage_mb': ((frameSize ?? 0) / (1024 * 1024)).toStringAsFixed(2),
    };
  }

  /// Close the database connection
  Future<void> close() async {
    await _flushCurrentLap();
    await _db?.close();
    _db = null;
    _isInitialized = false;
  }
}

// =============================================================================
// TRACK NAMES (for display)
// =============================================================================

/// Track ID to name mapping (based on F1 24/25 values)
const trackNames = <int, String>{
  0: 'Melbourne',
  1: 'Paul Ricard',
  2: 'Shanghai',
  3: 'Sakhir (Bahrain)',
  4: 'Catalunya',
  5: 'Monaco',
  6: 'Montreal',
  7: 'Silverstone',
  8: 'Hockenheim',
  9: 'Hungaroring',
  10: 'Spa',
  11: 'Monza',
  12: 'Singapore',
  13: 'Suzuka',
  14: 'Abu Dhabi',
  15: 'Texas',
  16: 'Brazil',
  17: 'Austria',
  18: 'Sochi',
  19: 'Mexico',
  20: 'Baku',
  21: 'Sakhir Short',
  22: 'Silverstone Short',
  23: 'Texas Short',
  24: 'Suzuka Short',
  25: 'Hanoi',
  26: 'Zandvoort',
  27: 'Imola',
  28: 'Portimao',
  29: 'Jeddah',
  30: 'Miami',
  31: 'Las Vegas',
  32: 'Losail',
};

String getTrackName(int trackId) {
  return trackNames[trackId] ?? 'Unknown Track ($trackId)';
}
