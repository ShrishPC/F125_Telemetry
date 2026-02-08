// =============================================================================
// F1 25 Telemetry Packet Parser
// =============================================================================
//
// Binary packet parser for Codemasters F1 telemetry data.
// Uses ByteData for efficient little-endian binary decoding.
//
// PACKET FORMAT ASSUMPTIONS (F1 25 based on F1 24 specification):
// ----------------------------------------------------------------
// - All data is packed (no padding between fields)
// - Little-endian byte order for multi-byte values
// - Standard data types: uint8, int8, uint16, int16, uint32, float, uint64
// - Packet header is 29 bytes (F1 24) or 30 bytes (F1 25 with additional field)
// - Each packet type has a fixed structure
//
// COMPATIBILITY NOTES:
// --------------------
// - F1 25 (format 2025) is assumed to be structurally similar to F1 24
// - Minor field additions may exist; parser handles gracefully
// - Format version is checked to adjust for known differences
//
// PACKET TYPES:
// -------------
// ID 0:  Motion           - Car physics/position data (22 cars)
// ID 1:  Session          - Track, weather, session info
// ID 2:  Lap Data         - Lap times, positions (22 cars)
// ID 3:  Event            - Session events (start, finish, penalties)
// ID 4:  Participants     - Driver names, teams
// ID 5:  Car Setups       - Car setup data
// ID 6:  Car Telemetry    - Speed, RPM, inputs (22 cars) ★ PRIMARY
// ID 7:  Car Status       - Fuel, tyres, ERS, DRS (22 cars) ★ PRIMARY
// ID 8:  Final Classification
// ID 9:  Lobby Info
// ID 10: Car Damage
// ID 11: Session History  - Lap/sector history
// ID 12: Tyre Sets
// ID 13: Motion Ex        - Extended motion data
//
// =============================================================================

import 'dart:typed_data';

// =============================================================================
// PACKET HEADER (Common to all packets)
// =============================================================================

/// Packet header present at the start of every F1 telemetry packet.
///
/// Size: 29 bytes (F1 24) or 30 bytes (F1 25)
///
/// ## Byte Layout (F1 24/25):
/// ```
/// Offset | Size | Type   | Field
/// -------|------|--------|----------------------------------
/// 0      | 2    | uint16 | packetFormat (2024, 2025)
/// 2      | 1    | uint8  | gameYear (24, 25)
/// 3      | 1    | uint8  | gameMajorVersion
/// 4      | 1    | uint8  | gameMinorVersion
/// 5      | 1    | uint8  | packetVersion
/// 6      | 1    | uint8  | packetId (0-13)
/// 7      | 8    | uint64 | sessionUid
/// 15     | 4    | float  | sessionTime (seconds)
/// 19     | 4    | uint32 | frameIdentifier
/// 23     | 4    | uint32 | overallFrameIdentifier (F1 25)
/// 27     | 1    | uint8  | playerCarIndex (0-21)
/// 28     | 1    | uint8  | secondaryPlayerCarIndex (255 if none)
/// ```
class PacketHeader {
  /// Format year (2024, 2025, etc.)
  final int packetFormat;

  /// Game year (24, 25)
  final int gameYear;

  /// Game major version
  final int gameMajorVersion;

  /// Game minor version
  final int gameMinorVersion;

  /// Version of this packet type
  final int packetVersion;

  /// Packet type identifier (0-13)
  final int packetId;

  /// Unique session identifier
  final int sessionUid;

  /// Session time in seconds
  final double sessionTime;

  /// Frame the data was retrieved on
  final int frameIdentifier;

  /// Overall frame identifier (F1 25)
  final int overallFrameIdentifier;

  /// Index of player's car (0-21)
  final int playerCarIndex;

  /// Index of secondary player's car (split-screen, 255 if none)
  final int secondaryPlayerCarIndex;

  const PacketHeader({
    required this.packetFormat,
    required this.gameYear,
    required this.gameMajorVersion,
    required this.gameMinorVersion,
    required this.packetVersion,
    required this.packetId,
    required this.sessionUid,
    required this.sessionTime,
    required this.frameIdentifier,
    required this.overallFrameIdentifier,
    required this.playerCarIndex,
    required this.secondaryPlayerCarIndex,
  });

  /// Whether this is F1 25 format
  bool get isF125 => packetFormat >= 2025;

  /// Whether this is F1 24 format
  bool get isF124 => packetFormat == 2024;

  /// Size of header in bytes (varies by game version)
  static int headerSize(int packetFormat) => packetFormat >= 2025 ? 30 : 29;

  /// Header size for this packet
  int get size => headerSize(packetFormat);

  @override
  String toString() =>
      'PacketHeader(id: $packetId, format: $packetFormat, player: $playerCarIndex)';
}

// =============================================================================
// TELEMETRY FRAME - Main output data model
// =============================================================================

/// Aggregated telemetry frame containing parsed data from multiple packets.
///
/// This is the primary output model for UI consumption, combining data from:
/// - CarTelemetryData (speed, RPM, gear, inputs)
/// - LapData (lap times, sector times)
/// - CarStatusData (ERS, DRS, tyre temps)
class TelemetryFrame {
  /// Session timestamp in seconds
  final double sessionTime;

  /// Frame identifier from game
  final int frameId;

  /// Player car index (0-21)
  final int playerIndex;

  // --- Car Telemetry Data (Packet ID 6) ---

  /// Speed in km/h
  final int speed;

  /// Engine RPM
  final int rpm;

  /// Current gear (-1=R, 0=N, 1-8)
  final int gear;

  /// Throttle application (0.0 - 1.0)
  final double throttle;

  /// Brake application (0.0 - 1.0)
  final double brake;

  /// Steering angle (-1.0 left to 1.0 right)
  final double steering;

  /// DRS status (0=off, 1=on)
  final int drs;

  /// Rev lights percentage (0-100)
  final int revLightsPercent;

  /// Engine temperature in Celsius
  final int engineTemp;

  // --- Lap Data (Packet ID 2) ---

  /// Current lap time in seconds
  final double currentLapTime;

  /// Last lap time in seconds
  final double lastLapTime;

  /// Best lap time in seconds
  final double bestLapTime;

  /// Sector 1 time in seconds (current lap)
  final double sector1Time;

  /// Sector 2 time in seconds (current lap)
  final double sector2Time;

  /// Current lap number
  final int currentLapNum;

  /// Race position (1-22)
  final int position;

  // --- Car Status Data (Packet ID 7) ---

  /// ERS deployment mode (0-3)
  final int ersDeployMode;

  /// ERS stored energy (Joules)
  final double ersStoreEnergy;

  /// ERS harvest mode MG-U K
  final double ersHarvestModeK;

  /// ERS harvest mode MG-U H
  final double ersHarvestModeH;

  /// DRS allowed (0=not allowed, 1=allowed)
  final int drsAllowed;

  /// Tyre surface temperature front-left (Celsius)
  final int tyreTempFL;

  /// Tyre surface temperature front-right (Celsius)
  final int tyreTempFR;

  /// Tyre surface temperature rear-left (Celsius)
  final int tyreTempRL;

  /// Tyre surface temperature rear-right (Celsius)
  final int tyreTempRR;

  /// Actual tyre compound
  final TyreCompound tyreCompound;

  /// Fuel remaining in tank (kg)
  final double fuelInTank;

  /// Fuel remaining in laps
  final double fuelRemainingLaps;

  const TelemetryFrame({
    required this.sessionTime,
    required this.frameId,
    required this.playerIndex,
    // Telemetry
    required this.speed,
    required this.rpm,
    required this.gear,
    required this.throttle,
    required this.brake,
    required this.steering,
    required this.drs,
    required this.revLightsPercent,
    required this.engineTemp,
    // Lap data
    required this.currentLapTime,
    required this.lastLapTime,
    required this.bestLapTime,
    required this.sector1Time,
    required this.sector2Time,
    required this.currentLapNum,
    required this.position,
    // Car status
    required this.ersDeployMode,
    required this.ersStoreEnergy,
    required this.ersHarvestModeK,
    required this.ersHarvestModeH,
    required this.drsAllowed,
    required this.tyreTempFL,
    required this.tyreTempFR,
    required this.tyreTempRL,
    required this.tyreTempRR,
    required this.tyreCompound,
    required this.fuelInTank,
    required this.fuelRemainingLaps,
  });

  /// Create an empty/default frame
  factory TelemetryFrame.empty() => const TelemetryFrame(
        sessionTime: 0,
        frameId: 0,
        playerIndex: 0,
        speed: 0,
        rpm: 0,
        gear: 0,
        throttle: 0,
        brake: 0,
        steering: 0,
        drs: 0,
        revLightsPercent: 0,
        engineTemp: 0,
        currentLapTime: 0,
        lastLapTime: 0,
        bestLapTime: 0,
        sector1Time: 0,
        sector2Time: 0,
        currentLapNum: 0,
        position: 0,
        ersDeployMode: 0,
        ersStoreEnergy: 0,
        ersHarvestModeK: 0,
        ersHarvestModeH: 0,
        drsAllowed: 0,
        tyreTempFL: 0,
        tyreTempFR: 0,
        tyreTempRL: 0,
        tyreTempRR: 0,
        tyreCompound: TyreCompound.unknown,
        fuelInTank: 0,
        fuelRemainingLaps: 0,
      );

  /// Copy with updated fields
  TelemetryFrame copyWith({
    double? sessionTime,
    int? frameId,
    int? playerIndex,
    int? speed,
    int? rpm,
    int? gear,
    double? throttle,
    double? brake,
    double? steering,
    int? drs,
    int? revLightsPercent,
    int? engineTemp,
    double? currentLapTime,
    double? lastLapTime,
    double? bestLapTime,
    double? sector1Time,
    double? sector2Time,
    int? currentLapNum,
    int? position,
    int? ersDeployMode,
    double? ersStoreEnergy,
    double? ersHarvestModeK,
    double? ersHarvestModeH,
    int? drsAllowed,
    int? tyreTempFL,
    int? tyreTempFR,
    int? tyreTempRL,
    int? tyreTempRR,
    TyreCompound? tyreCompound,
    double? fuelInTank,
    double? fuelRemainingLaps,
  }) {
    return TelemetryFrame(
      sessionTime: sessionTime ?? this.sessionTime,
      frameId: frameId ?? this.frameId,
      playerIndex: playerIndex ?? this.playerIndex,
      speed: speed ?? this.speed,
      rpm: rpm ?? this.rpm,
      gear: gear ?? this.gear,
      throttle: throttle ?? this.throttle,
      brake: brake ?? this.brake,
      steering: steering ?? this.steering,
      drs: drs ?? this.drs,
      revLightsPercent: revLightsPercent ?? this.revLightsPercent,
      engineTemp: engineTemp ?? this.engineTemp,
      currentLapTime: currentLapTime ?? this.currentLapTime,
      lastLapTime: lastLapTime ?? this.lastLapTime,
      bestLapTime: bestLapTime ?? this.bestLapTime,
      sector1Time: sector1Time ?? this.sector1Time,
      sector2Time: sector2Time ?? this.sector2Time,
      currentLapNum: currentLapNum ?? this.currentLapNum,
      position: position ?? this.position,
      ersDeployMode: ersDeployMode ?? this.ersDeployMode,
      ersStoreEnergy: ersStoreEnergy ?? this.ersStoreEnergy,
      ersHarvestModeK: ersHarvestModeK ?? this.ersHarvestModeK,
      ersHarvestModeH: ersHarvestModeH ?? this.ersHarvestModeH,
      drsAllowed: drsAllowed ?? this.drsAllowed,
      tyreTempFL: tyreTempFL ?? this.tyreTempFL,
      tyreTempFR: tyreTempFR ?? this.tyreTempFR,
      tyreTempRL: tyreTempRL ?? this.tyreTempRL,
      tyreTempRR: tyreTempRR ?? this.tyreTempRR,
      tyreCompound: tyreCompound ?? this.tyreCompound,
      fuelInTank: fuelInTank ?? this.fuelInTank,
      fuelRemainingLaps: fuelRemainingLaps ?? this.fuelRemainingLaps,
    );
  }

  /// Format lap time as MM:SS.mmm
  static String formatLapTime(double seconds) {
    if (seconds <= 0) return '--:--.---';
    final mins = (seconds / 60).floor();
    final secs = seconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toStringAsFixed(3).padLeft(6, '0')}';
  }

  /// Format sector time as SS.mmm
  static String formatSectorTime(double seconds) {
    if (seconds <= 0) return '--.---';
    return seconds.toStringAsFixed(3);
  }

  @override
  String toString() => 'TelemetryFrame('
      'speed: $speed km/h, '
      'rpm: $rpm, '
      'gear: $gear, '
      'throttle: ${(throttle * 100).toInt()}%, '
      'brake: ${(brake * 100).toInt()}%)';
}

// =============================================================================
// ENUMS
// =============================================================================

/// Tyre compound types
enum TyreCompound {
  unknown(0),
  hyperSoft(16),
  ultraSoft(17),
  superSoft(18),
  soft(19),
  medium(20),
  hard(21),
  superHard(22),
  intermediate(7),
  wet(8),
  // F1 Classic
  classicDry(9),
  classicWet(10),
  // F2
  f2SuperSoft(11),
  f2Soft(12),
  f2Medium(13),
  f2Hard(14),
  f2Wet(15),
  // Modern simplified (F1 23+)
  c5(19), // Softest
  c4(20),
  c3(21),
  c2(22),
  c1(23); // Hardest

  final int value;
  const TyreCompound(this.value);

  static TyreCompound fromValue(int value) {
    return TyreCompound.values.firstWhere(
      (e) => e.value == value,
      orElse: () => TyreCompound.unknown,
    );
  }
}

/// ERS deployment modes
enum ErsDeployMode {
  none(0),
  medium(1),
  hotlap(2),
  overtake(3);

  final int value;
  const ErsDeployMode(this.value);

  static ErsDeployMode fromValue(int value) {
    return ErsDeployMode.values.firstWhere(
      (e) => e.value == value,
      orElse: () => ErsDeployMode.none,
    );
  }
}

// =============================================================================
// PACKET PARSER
// =============================================================================

/// Parser for Codemasters F1 telemetry packets.
///
/// Provides static methods to parse raw UDP packet bytes into typed data.
///
/// ## Usage:
/// ```dart
/// final packet = TelemetryPacket(...); // From UDP listener
/// final header = F1PacketParser.parseHeader(packet.data);
///
/// if (header.packetId == PacketId.carTelemetry) {
///   final telemetry = F1PacketParser.parseCarTelemetry(
///     packet.data,
///     header.playerCarIndex,
///   );
/// }
/// ```
class F1PacketParser {
  // Private constructor - all methods are static
  F1PacketParser._();

  // ---------------------------------------------------------------------------
  // Header Parsing
  // ---------------------------------------------------------------------------

  /// Parse packet header from raw bytes.
  ///
  /// Header is present at the start of every packet (bytes 0-28 or 0-29).
  static PacketHeader parseHeader(Uint8List data) {
    if (data.length < 29) {
      throw FormatException('Packet too small for header: ${data.length} bytes');
    }

    final bd = ByteData.sublistView(data);

    // Determine format version first to know header size
    final packetFormat = bd.getUint16(0, Endian.little);
    final isF125 = packetFormat >= 2025;

    return PacketHeader(
      packetFormat: packetFormat,
      gameYear: bd.getUint8(2),
      gameMajorVersion: bd.getUint8(3),
      gameMinorVersion: bd.getUint8(4),
      packetVersion: bd.getUint8(5),
      packetId: bd.getUint8(6),
      sessionUid: bd.getUint64(7, Endian.little),
      sessionTime: bd.getFloat32(15, Endian.little),
      frameIdentifier: bd.getUint32(19, Endian.little),
      // F1 25 has additional overallFrameIdentifier field
      overallFrameIdentifier: isF125 ? bd.getUint32(23, Endian.little) : 0,
      playerCarIndex: bd.getUint8(isF125 ? 27 : 23),
      secondaryPlayerCarIndex: bd.getUint8(isF125 ? 28 : 24),
    );
  }

  // ---------------------------------------------------------------------------
  // Car Telemetry Parsing (Packet ID 6)
  // ---------------------------------------------------------------------------

  /// Size of CarTelemetryData struct for one car (60 bytes F1 24/25)
  static const int _carTelemetryDataSize = 60;

  /// Offset of car telemetry array from start of packet
  static int _carTelemetryArrayOffset(int packetFormat) =>
      packetFormat >= 2025 ? 30 : 29;

  /// Parse car telemetry data for a specific car.
  ///
  /// ## CarTelemetryData Byte Layout (60 bytes per car):
  /// ```
  /// Offset | Size | Type   | Field
  /// -------|------|--------|----------------------------------
  /// 0      | 2    | uint16 | speed (km/h)
  /// 2      | 4    | float  | throttle (0.0-1.0)
  /// 6      | 4    | float  | steer (-1.0 to 1.0)
  /// 10     | 4    | float  | brake (0.0-1.0)
  /// 14     | 1    | uint8  | clutch (0-100)
  /// 15     | 1    | int8   | gear (-1=R, 0=N, 1-8)
  /// 16     | 2    | uint16 | engineRPM
  /// 18     | 1    | uint8  | drs (0=off, 1=on)
  /// 19     | 1    | uint8  | revLightsPercent (0-100)
  /// 20     | 2    | uint16 | revLightsBitValue
  /// 22     | 8    | uint16 | brakesTemperature[4] (FL,FR,RL,RR)
  /// 30     | 8    | uint8  | tyresSurfaceTemperature[4]
  /// 38     | 8    | uint8  | tyresInnerTemperature[4]
  /// 46     | 2    | uint16 | engineTemperature
  /// 48     | 16   | float  | tyresPressure[4]
  /// 64     | 4    | uint8  | surfaceType[4]
  /// ```
  ///
  /// Returns null if data is invalid or car index out of range.
  static CarTelemetryData? parseCarTelemetry(
    Uint8List data,
    int carIndex, {
    int? packetFormat,
  }) {
    final format = packetFormat ?? _detectPacketFormat(data);
    final headerOffset = _carTelemetryArrayOffset(format);
    final carOffset = headerOffset + (carIndex * _carTelemetryDataSize);

    // Validate we have enough data
    if (data.length < carOffset + _carTelemetryDataSize) {
      return null;
    }

    final bd = ByteData.sublistView(data, carOffset);

    return CarTelemetryData(
      speed: bd.getUint16(0, Endian.little),
      throttle: bd.getFloat32(2, Endian.little),
      steer: bd.getFloat32(6, Endian.little),
      brake: bd.getFloat32(10, Endian.little),
      clutch: bd.getUint8(14),
      gear: bd.getInt8(15),
      engineRpm: bd.getUint16(16, Endian.little),
      drs: bd.getUint8(18),
      revLightsPercent: bd.getUint8(19),
      revLightsBitValue: bd.getUint16(20, Endian.little),
      brakesTempFL: bd.getUint16(22, Endian.little),
      brakesTempFR: bd.getUint16(24, Endian.little),
      brakesTempRL: bd.getUint16(26, Endian.little),
      brakesTempRR: bd.getUint16(28, Endian.little),
      tyresSurfaceTempFL: bd.getUint8(30),
      tyresSurfaceTempFR: bd.getUint8(31),
      tyresSurfaceTempRL: bd.getUint8(32),
      tyresSurfaceTempRR: bd.getUint8(33),
      tyresInnerTempFL: bd.getUint8(34),
      tyresInnerTempFR: bd.getUint8(35),
      tyresInnerTempRL: bd.getUint8(36),
      tyresInnerTempRR: bd.getUint8(37),
      engineTemperature: bd.getUint16(38, Endian.little),
      tyresPressureFL: bd.getFloat32(40, Endian.little),
      tyresPressureFR: bd.getFloat32(44, Endian.little),
      tyresPressureRL: bd.getFloat32(48, Endian.little),
      tyresPressureRR: bd.getFloat32(52, Endian.little),
      surfaceTypeFL: bd.getUint8(56),
      surfaceTypeFR: bd.getUint8(57),
      surfaceTypeRL: bd.getUint8(58),
      surfaceTypeRR: bd.getUint8(59),
    );
  }

  // ---------------------------------------------------------------------------
  // Lap Data Parsing (Packet ID 2)
  // ---------------------------------------------------------------------------

  /// Size of LapData struct for one car (57 bytes F1 24, ~60 bytes F1 25)
  static const int _lapDataSizeF124 = 57;
  static const int _lapDataSizeF125 = 60;

  /// Parse lap data for a specific car.
  ///
  /// ## LapData Byte Layout (F1 24: 57 bytes per car):
  /// ```
  /// Offset | Size | Type   | Field
  /// -------|------|--------|----------------------------------
  /// 0      | 4    | uint32 | lastLapTimeInMS
  /// 4      | 4    | uint32 | currentLapTimeInMS
  /// 8      | 2    | uint16 | sector1TimeInMS
  /// 10     | 1    | uint8  | sector1TimeMinutes
  /// 11     | 2    | uint16 | sector2TimeInMS
  /// 13     | 1    | uint8  | sector2TimeMinutes
  /// 14     | 2    | uint16 | deltaToCarInFrontInMS
  /// 16     | 2    | uint16 | deltaToRaceLeaderInMS
  /// 18     | 4    | float  | lapDistance
  /// 22     | 4    | float  | totalDistance
  /// 26     | 4    | float  | safetyCarDelta
  /// 30     | 1    | uint8  | carPosition
  /// 31     | 1    | uint8  | currentLapNum
  /// 32     | 1    | uint8  | pitStatus
  /// 33     | 1    | uint8  | numPitStops
  /// 34     | 1    | uint8  | sector
  /// 35     | 1    | uint8  | currentLapInvalid
  /// 36     | 1    | uint8  | penalties
  /// 37     | 1    | uint8  | totalWarnings
  /// 38     | 1    | uint8  | cornerCuttingWarnings
  /// 39     | 1    | uint8  | numUnservedDriveThroughPens
  /// 40     | 1    | uint8  | numUnservedStopGoPens
  /// 41     | 1    | uint8  | gridPosition
  /// 42     | 1    | uint8  | driverStatus
  /// 43     | 1    | uint8  | resultStatus
  /// 44     | 1    | uint8  | pitLaneTimerActive
  /// 45     | 2    | uint16 | pitLaneTimeInLaneInMS
  /// 47     | 2    | uint16 | pitStopTimerInMS
  /// 49     | 1    | uint8  | pitStopShouldServePen
  /// 50     | 4    | float  | speedTrapFastestSpeed
  /// 54     | 1    | uint8  | speedTrapFastestLap
  /// 55     | 1    | uint8  | deltaToCarInFrontMinutes (F1 24+)
  /// 56     | 1    | uint8  | deltaToRaceLeaderMinutes (F1 24+)
  /// ```
  static LapData? parseLapData(
    Uint8List data,
    int carIndex, {
    int? packetFormat,
  }) {
    final format = packetFormat ?? _detectPacketFormat(data);
    final headerSize = format >= 2025 ? 30 : 29;
    final lapDataSize = format >= 2025 ? _lapDataSizeF125 : _lapDataSizeF124;
    final carOffset = headerSize + (carIndex * lapDataSize);

    if (data.length < carOffset + lapDataSize) {
      return null;
    }

    final bd = ByteData.sublistView(data, carOffset);

    return LapData(
      lastLapTimeMs: bd.getUint32(0, Endian.little),
      currentLapTimeMs: bd.getUint32(4, Endian.little),
      sector1TimeMs: bd.getUint16(8, Endian.little),
      sector1TimeMinutes: bd.getUint8(10),
      sector2TimeMs: bd.getUint16(11, Endian.little),
      sector2TimeMinutes: bd.getUint8(13),
      deltaToCarInFrontMs: bd.getUint16(14, Endian.little),
      deltaToRaceLeaderMs: bd.getUint16(16, Endian.little),
      lapDistance: bd.getFloat32(18, Endian.little),
      totalDistance: bd.getFloat32(22, Endian.little),
      safetyCarDelta: bd.getFloat32(26, Endian.little),
      carPosition: bd.getUint8(30),
      currentLapNum: bd.getUint8(31),
      pitStatus: bd.getUint8(32),
      numPitStops: bd.getUint8(33),
      sector: bd.getUint8(34),
      currentLapInvalid: bd.getUint8(35) == 1,
      penalties: bd.getUint8(36),
      gridPosition: bd.getUint8(41),
      driverStatus: bd.getUint8(42),
      resultStatus: bd.getUint8(43),
    );
  }

  // ---------------------------------------------------------------------------
  // Car Status Parsing (Packet ID 7)
  // ---------------------------------------------------------------------------

  /// Size of CarStatusData struct for one car (55 bytes F1 24)
  static const int _carStatusDataSize = 55;

  /// Parse car status data for a specific car.
  ///
  /// ## CarStatusData Byte Layout (55 bytes per car):
  /// ```
  /// Offset | Size | Type   | Field
  /// -------|------|--------|----------------------------------
  /// 0      | 1    | uint8  | tractionControl (0=off, 1=med, 2=full)
  /// 1      | 1    | uint8  | antiLockBrakes (0=off, 1=on)
  /// 2      | 1    | uint8  | fuelMix (0-3)
  /// 3      | 1    | uint8  | frontBrakeBias
  /// 4      | 1    | uint8  | pitLimiterStatus
  /// 5      | 4    | float  | fuelInTank (kg)
  /// 9      | 4    | float  | fuelCapacity
  /// 13     | 4    | float  | fuelRemainingLaps
  /// 17     | 2    | uint16 | maxRPM
  /// 19     | 2    | uint16 | idleRPM
  /// 21     | 1    | uint8  | maxGears
  /// 22     | 1    | uint8  | drsAllowed (0=not allowed, 1=allowed)
  /// 23     | 2    | uint16 | drsActivationDistance
  /// 25     | 1    | uint8  | actualTyreCompound
  /// 26     | 1    | uint8  | visualTyreCompound
  /// 27     | 1    | uint8  | tyresAgeLaps
  /// 28     | 1    | int8   | vehicleFiaFlags
  /// 29     | 1    | uint8  | enginePowerICE
  /// 30     | 1    | uint8  | enginePowerMGUK
  /// 31     | 4    | float  | ersStoreEnergy (Joules)
  /// 35     | 1    | uint8  | ersDeployMode (0-3)
  /// 36     | 4    | float  | ersHarvestedThisLapMGUK
  /// 40     | 4    | float  | ersHarvestedThisLapMGUH
  /// 44     | 4    | float  | ersDeployedThisLap
  /// 48     | 1    | uint8  | networkPaused
  /// ```
  static CarStatusData? parseCarStatus(
    Uint8List data,
    int carIndex, {
    int? packetFormat,
  }) {
    final format = packetFormat ?? _detectPacketFormat(data);
    final headerSize = format >= 2025 ? 30 : 29;
    final carOffset = headerSize + (carIndex * _carStatusDataSize);

    if (data.length < carOffset + _carStatusDataSize) {
      return null;
    }

    final bd = ByteData.sublistView(data, carOffset);

    return CarStatusData(
      tractionControl: bd.getUint8(0),
      antiLockBrakes: bd.getUint8(1) == 1,
      fuelMix: bd.getUint8(2),
      frontBrakeBias: bd.getUint8(3),
      pitLimiterOn: bd.getUint8(4) == 1,
      fuelInTank: bd.getFloat32(5, Endian.little),
      fuelCapacity: bd.getFloat32(9, Endian.little),
      fuelRemainingLaps: bd.getFloat32(13, Endian.little),
      maxRpm: bd.getUint16(17, Endian.little),
      idleRpm: bd.getUint16(19, Endian.little),
      maxGears: bd.getUint8(21),
      drsAllowed: bd.getUint8(22) == 1,
      drsActivationDistance: bd.getUint16(23, Endian.little),
      actualTyreCompound: bd.getUint8(25),
      visualTyreCompound: bd.getUint8(26),
      tyresAgeLaps: bd.getUint8(27),
      vehicleFiaFlags: bd.getInt8(28),
      enginePowerIce: bd.getUint8(29),
      enginePowerMguk: bd.getUint8(30),
      ersStoreEnergy: bd.getFloat32(31, Endian.little),
      ersDeployMode: bd.getUint8(35),
      ersHarvestedMguk: bd.getFloat32(36, Endian.little),
      ersHarvestedMguh: bd.getFloat32(40, Endian.little),
      ersDeployedThisLap: bd.getFloat32(44, Endian.little),
    );
  }

  // ---------------------------------------------------------------------------
  // Utility Methods
  // ---------------------------------------------------------------------------

  /// Detect packet format from raw bytes
  static int _detectPacketFormat(Uint8List data) {
    if (data.length < 2) return 2024; // Default fallback
    final bd = ByteData.sublistView(data);
    return bd.getUint16(0, Endian.little);
  }

  /// Get packet ID from raw bytes
  static int getPacketId(Uint8List data) {
    if (data.length < 7) return -1;
    return data[6];
  }

  /// Build a TelemetryFrame from parsed packet data
  static TelemetryFrame buildFrame({
    required PacketHeader header,
    CarTelemetryData? carTelemetry,
    LapData? lapData,
    CarStatusData? carStatus,
    TelemetryFrame? previous,
  }) {
    // Start with previous frame or empty
    final base = previous ?? TelemetryFrame.empty();

    return base.copyWith(
      sessionTime: header.sessionTime,
      frameId: header.frameIdentifier,
      playerIndex: header.playerCarIndex,
      // Car telemetry
      speed: carTelemetry?.speed ?? base.speed,
      rpm: carTelemetry?.engineRpm ?? base.rpm,
      gear: carTelemetry?.gear ?? base.gear,
      throttle: carTelemetry?.throttle ?? base.throttle,
      brake: carTelemetry?.brake ?? base.brake,
      steering: carTelemetry?.steer ?? base.steering,
      drs: carTelemetry?.drs ?? base.drs,
      revLightsPercent: carTelemetry?.revLightsPercent ?? base.revLightsPercent,
      engineTemp: carTelemetry?.engineTemperature ?? base.engineTemp,
      // Lap data
      currentLapTime: lapData != null
          ? lapData.currentLapTimeMs / 1000.0
          : base.currentLapTime,
      lastLapTime:
          lapData != null ? lapData.lastLapTimeMs / 1000.0 : base.lastLapTime,
      sector1Time:
          lapData != null ? lapData.sector1TimeSeconds : base.sector1Time,
      sector2Time:
          lapData != null ? lapData.sector2TimeSeconds : base.sector2Time,
      currentLapNum: lapData?.currentLapNum ?? base.currentLapNum,
      position: lapData?.carPosition ?? base.position,
      // Car status
      ersDeployMode: carStatus?.ersDeployMode ?? base.ersDeployMode,
      ersStoreEnergy: carStatus?.ersStoreEnergy ?? base.ersStoreEnergy,
      ersHarvestModeK: carStatus?.ersHarvestedMguk ?? base.ersHarvestModeK,
      ersHarvestModeH: carStatus?.ersHarvestedMguh ?? base.ersHarvestModeH,
      drsAllowed: (carStatus?.drsAllowed ?? false) ? 1 : 0,
      tyreTempFL: carTelemetry?.tyresSurfaceTempFL ?? base.tyreTempFL,
      tyreTempFR: carTelemetry?.tyresSurfaceTempFR ?? base.tyreTempFR,
      tyreTempRL: carTelemetry?.tyresSurfaceTempRL ?? base.tyreTempRL,
      tyreTempRR: carTelemetry?.tyresSurfaceTempRR ?? base.tyreTempRR,
      tyreCompound: carStatus != null
          ? TyreCompound.fromValue(carStatus.actualTyreCompound)
          : base.tyreCompound,
      fuelInTank: carStatus?.fuelInTank ?? base.fuelInTank,
      fuelRemainingLaps: carStatus?.fuelRemainingLaps ?? base.fuelRemainingLaps,
    );
  }
}

// =============================================================================
// INTERMEDIATE DATA STRUCTURES
// =============================================================================

/// Raw parsed car telemetry data from Packet ID 6.
class CarTelemetryData {
  final int speed;
  final double throttle;
  final double steer;
  final double brake;
  final int clutch;
  final int gear;
  final int engineRpm;
  final int drs;
  final int revLightsPercent;
  final int revLightsBitValue;
  final int brakesTempFL;
  final int brakesTempFR;
  final int brakesTempRL;
  final int brakesTempRR;
  final int tyresSurfaceTempFL;
  final int tyresSurfaceTempFR;
  final int tyresSurfaceTempRL;
  final int tyresSurfaceTempRR;
  final int tyresInnerTempFL;
  final int tyresInnerTempFR;
  final int tyresInnerTempRL;
  final int tyresInnerTempRR;
  final int engineTemperature;
  final double tyresPressureFL;
  final double tyresPressureFR;
  final double tyresPressureRL;
  final double tyresPressureRR;
  final int surfaceTypeFL;
  final int surfaceTypeFR;
  final int surfaceTypeRL;
  final int surfaceTypeRR;

  const CarTelemetryData({
    required this.speed,
    required this.throttle,
    required this.steer,
    required this.brake,
    required this.clutch,
    required this.gear,
    required this.engineRpm,
    required this.drs,
    required this.revLightsPercent,
    required this.revLightsBitValue,
    required this.brakesTempFL,
    required this.brakesTempFR,
    required this.brakesTempRL,
    required this.brakesTempRR,
    required this.tyresSurfaceTempFL,
    required this.tyresSurfaceTempFR,
    required this.tyresSurfaceTempRL,
    required this.tyresSurfaceTempRR,
    required this.tyresInnerTempFL,
    required this.tyresInnerTempFR,
    required this.tyresInnerTempRL,
    required this.tyresInnerTempRR,
    required this.engineTemperature,
    required this.tyresPressureFL,
    required this.tyresPressureFR,
    required this.tyresPressureRL,
    required this.tyresPressureRR,
    required this.surfaceTypeFL,
    required this.surfaceTypeFR,
    required this.surfaceTypeRL,
    required this.surfaceTypeRR,
  });

  @override
  String toString() =>
      'CarTelemetry(speed: $speed, rpm: $engineRpm, gear: $gear)';
}

/// Raw parsed lap data from Packet ID 2.
class LapData {
  final int lastLapTimeMs;
  final int currentLapTimeMs;
  final int sector1TimeMs;
  final int sector1TimeMinutes;
  final int sector2TimeMs;
  final int sector2TimeMinutes;
  final int deltaToCarInFrontMs;
  final int deltaToRaceLeaderMs;
  final double lapDistance;
  final double totalDistance;
  final double safetyCarDelta;
  final int carPosition;
  final int currentLapNum;
  final int pitStatus;
  final int numPitStops;
  final int sector;
  final bool currentLapInvalid;
  final int penalties;
  final int gridPosition;
  final int driverStatus;
  final int resultStatus;

  const LapData({
    required this.lastLapTimeMs,
    required this.currentLapTimeMs,
    required this.sector1TimeMs,
    required this.sector1TimeMinutes,
    required this.sector2TimeMs,
    required this.sector2TimeMinutes,
    required this.deltaToCarInFrontMs,
    required this.deltaToRaceLeaderMs,
    required this.lapDistance,
    required this.totalDistance,
    required this.safetyCarDelta,
    required this.carPosition,
    required this.currentLapNum,
    required this.pitStatus,
    required this.numPitStops,
    required this.sector,
    required this.currentLapInvalid,
    required this.penalties,
    required this.gridPosition,
    required this.driverStatus,
    required this.resultStatus,
  });

  /// Sector 1 time in seconds (combining minutes and ms)
  double get sector1TimeSeconds =>
      (sector1TimeMinutes * 60) + (sector1TimeMs / 1000.0);

  /// Sector 2 time in seconds (combining minutes and ms)
  double get sector2TimeSeconds =>
      (sector2TimeMinutes * 60) + (sector2TimeMs / 1000.0);

  @override
  String toString() =>
      'LapData(lap: $currentLapNum, pos: $carPosition, time: ${currentLapTimeMs}ms)';
}

/// Raw parsed car status data from Packet ID 7.
class CarStatusData {
  final int tractionControl;
  final bool antiLockBrakes;
  final int fuelMix;
  final int frontBrakeBias;
  final bool pitLimiterOn;
  final double fuelInTank;
  final double fuelCapacity;
  final double fuelRemainingLaps;
  final int maxRpm;
  final int idleRpm;
  final int maxGears;
  final bool drsAllowed;
  final int drsActivationDistance;
  final int actualTyreCompound;
  final int visualTyreCompound;
  final int tyresAgeLaps;
  final int vehicleFiaFlags;
  final int enginePowerIce;
  final int enginePowerMguk;
  final double ersStoreEnergy;
  final int ersDeployMode;
  final double ersHarvestedMguk;
  final double ersHarvestedMguh;
  final double ersDeployedThisLap;

  const CarStatusData({
    required this.tractionControl,
    required this.antiLockBrakes,
    required this.fuelMix,
    required this.frontBrakeBias,
    required this.pitLimiterOn,
    required this.fuelInTank,
    required this.fuelCapacity,
    required this.fuelRemainingLaps,
    required this.maxRpm,
    required this.idleRpm,
    required this.maxGears,
    required this.drsAllowed,
    required this.drsActivationDistance,
    required this.actualTyreCompound,
    required this.visualTyreCompound,
    required this.tyresAgeLaps,
    required this.vehicleFiaFlags,
    required this.enginePowerIce,
    required this.enginePowerMguk,
    required this.ersStoreEnergy,
    required this.ersDeployMode,
    required this.ersHarvestedMguk,
    required this.ersHarvestedMguh,
    required this.ersDeployedThisLap,
  });

  @override
  String toString() =>
      'CarStatus(fuel: ${fuelInTank.toStringAsFixed(1)}kg, ers: $ersDeployMode)';
}

// =============================================================================
// PACKET ID CONSTANTS
// =============================================================================

/// Packet type identifiers
class PacketId {
  static const int motion = 0;
  static const int session = 1;
  static const int lapData = 2;
  static const int event = 3;
  static const int participants = 4;
  static const int carSetups = 5;
  static const int carTelemetry = 6;
  static const int carStatus = 7;
  static const int finalClassification = 8;
  static const int lobbyInfo = 9;
  static const int carDamage = 10;
  static const int sessionHistory = 11;
  static const int tyreSets = 12;
  static const int motionEx = 13;

  static String name(int id) => switch (id) {
        motion => 'Motion',
        session => 'Session',
        lapData => 'LapData',
        event => 'Event',
        participants => 'Participants',
        carSetups => 'CarSetups',
        carTelemetry => 'CarTelemetry',
        carStatus => 'CarStatus',
        finalClassification => 'FinalClassification',
        lobbyInfo => 'LobbyInfo',
        carDamage => 'CarDamage',
        sessionHistory => 'SessionHistory',
        tyreSets => 'TyreSets',
        motionEx => 'MotionEx',
        _ => 'Unknown($id)',
      };
}
