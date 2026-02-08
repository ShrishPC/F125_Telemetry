// =============================================================================
// F1 25 Lap Analysis Engine
// =============================================================================
//
// On-device telemetry analysis algorithms for post-session review.
// All computations run locally without external services.
//
// ALGORITHMS OVERVIEW:
// --------------------
//
// 1. SPEED VS DISTANCE TRACE
//    - Interpolate speed values to uniform distance intervals
//    - Smooth using simple moving average if needed
//    - O(n) time complexity where n = frame count
//
// 2. THROTTLE/BRAKE TRACE
//    - Plot raw values vs distance
//    - Identify lift points (throttle < 0.95 after being > 0.95)
//    - Identify brake points (brake > 0.1 after being < 0.1)
//
// 3. LAP OVERLAY COMPARISON
//    - Align laps by distance (not time) for fair comparison
//    - Interpolate both traces to common distance grid
//    - Calculate delta at each point
//
// 4. SECTOR TIME COMPARISON
//    - Bar chart of sector times per lap
//    - Highlight best sector times
//    - Calculate theoretical best lap
//
// 5. CONSISTENCY METRICS
//    - Lap time variance: σ² = Σ(xi - μ)² / n
//    - Smoothness score: inverse of steering input variance
//    - Brake point consistency: variance of brake application distances
//
// EFFICIENT LARGE DATASET HANDLING:
// ---------------------------------
// - Downsample for display (keep every Nth point for charts)
// - Stream processing where possible
// - Lazy computation (only calculate when needed)
// - Cache computed results
//
// =============================================================================

import 'dart:math' as math;
import 'lap_store.dart';

// =============================================================================
// ANALYSIS RESULTS - Data structures for computed analysis
// =============================================================================

/// Result of analyzing a single lap's telemetry data.
class LapAnalysis {
  final int lapId;
  final int lapNumber;
  final int lapTimeMs;
  final double trackLength;

  /// Speed trace: list of (distance, speed) points
  final List<TracePoint> speedTrace;

  /// Throttle trace: list of (distance, throttle) points
  final List<TracePoint> throttleTrace;

  /// Brake trace: list of (distance, brake) points
  final List<TracePoint> brakeTrace;

  /// Steering trace: list of (distance, steering) points
  final List<TracePoint> steeringTrace;

  /// Key events (brake points, apex, lift points)
  final List<LapEvent> events;

  /// Computed metrics
  final LapMetrics metrics;

  const LapAnalysis({
    required this.lapId,
    required this.lapNumber,
    required this.lapTimeMs,
    required this.trackLength,
    required this.speedTrace,
    required this.throttleTrace,
    required this.brakeTrace,
    required this.steeringTrace,
    required this.events,
    required this.metrics,
  });
}

/// A single point in a telemetry trace.
class TracePoint {
  final double distance;
  final double value;

  const TracePoint(this.distance, this.value);

  @override
  String toString() => 'TracePoint($distance, $value)';
}

/// Key driving events detected during lap analysis.
class LapEvent {
  final LapEventType type;
  final double distance;
  final double value;
  final String? description;

  const LapEvent({
    required this.type,
    required this.distance,
    required this.value,
    this.description,
  });
}

enum LapEventType {
  brakePoint,
  liftPoint,
  apex,
  fullThrottle,
  gearShift,
  drsOpen,
  drsClose,
}

/// Computed metrics for a lap.
class LapMetrics {
  /// Average speed in km/h
  final double avgSpeed;

  /// Maximum speed in km/h
  final int maxSpeed;

  /// Minimum speed (corner apex) in km/h
  final int minSpeed;

  /// Full throttle percentage (0-100)
  final double fullThrottlePercent;

  /// Coasting percentage (0-100)
  final double coastingPercent;

  /// Braking percentage (0-100)
  final double brakingPercent;

  /// Steering smoothness score (0-100, higher = smoother)
  final double steeringSmoothness;

  /// Throttle smoothness score (0-100)
  final double throttleSmoothness;

  /// Number of brake applications
  final int brakeApplications;

  /// Number of gear shifts
  final int gearShifts;

  /// Distance ratio (distance where full throttle)
  final double fullThrottleDistance;

  const LapMetrics({
    required this.avgSpeed,
    required this.maxSpeed,
    required this.minSpeed,
    required this.fullThrottlePercent,
    required this.coastingPercent,
    required this.brakingPercent,
    required this.steeringSmoothness,
    required this.throttleSmoothness,
    required this.brakeApplications,
    required this.gearShifts,
    required this.fullThrottleDistance,
  });

  factory LapMetrics.empty() => const LapMetrics(
        avgSpeed: 0,
        maxSpeed: 0,
        minSpeed: 0,
        fullThrottlePercent: 0,
        coastingPercent: 0,
        brakingPercent: 0,
        steeringSmoothness: 0,
        throttleSmoothness: 0,
        brakeApplications: 0,
        gearShifts: 0,
        fullThrottleDistance: 0,
      );
}

/// Comparison between two laps.
class LapComparison {
  final LapAnalysis referenceLap;
  final LapAnalysis comparedLap;

  /// Delta trace: positive = compared lap is slower
  final List<TracePoint> deltaTrace;

  /// Time difference at each distance point (in seconds)
  final List<TracePoint> timeDeltaTrace;

  /// Speed difference trace
  final List<TracePoint> speedDeltaTrace;

  /// Summary
  final ComparisonSummary summary;

  const LapComparison({
    required this.referenceLap,
    required this.comparedLap,
    required this.deltaTrace,
    required this.timeDeltaTrace,
    required this.speedDeltaTrace,
    required this.summary,
  });
}

/// Summary of lap comparison.
class ComparisonSummary {
  final int timeDifferenceMs;
  final double maxSpeedDiff;
  final double avgSpeedDiff;
  final List<SectorComparison> sectors;

  const ComparisonSummary({
    required this.timeDifferenceMs,
    required this.maxSpeedDiff,
    required this.avgSpeedDiff,
    required this.sectors,
  });
}

class SectorComparison {
  final int sector;
  final int referenceMs;
  final int comparedMs;
  final int differenceMs;

  const SectorComparison({
    required this.sector,
    required this.referenceMs,
    required this.comparedMs,
    required this.differenceMs,
  });

  bool get isFaster => differenceMs < 0;
}

/// Session-wide consistency analysis.
class ConsistencyAnalysis {
  final List<int> lapTimes;

  /// Lap time mean in ms
  final double mean;

  /// Lap time standard deviation in ms
  final double stdDev;

  /// Coefficient of variation (stdDev / mean) as percentage
  final double consistencyScore;

  /// Best lap time
  final int bestLapTime;

  /// Worst lap time
  final int worstLapTime;

  /// Theoretical best (sum of best sectors)
  final int theoreticalBest;

  /// Gap to theoretical best
  final int gapToTheoretical;

  const ConsistencyAnalysis({
    required this.lapTimes,
    required this.mean,
    required this.stdDev,
    required this.consistencyScore,
    required this.bestLapTime,
    required this.worstLapTime,
    required this.theoreticalBest,
    required this.gapToTheoretical,
  });
}

// =============================================================================
// LAP ANALYZER - Main analysis engine
// =============================================================================

/// Engine for analyzing stored lap telemetry data.
///
/// All analysis runs on-device with no external dependencies.
class LapAnalyzer {
  final LapStore _store;

  // Cache for computed analyses
  final Map<int, LapAnalysis> _analysisCache = {};

  LapAnalyzer(this._store);

  /// Analyze a single lap's telemetry.
  ///
  /// Results are cached for subsequent requests.
  Future<LapAnalysis> analyzeLap(StoredLap lap) async {
    // Check cache
    if (_analysisCache.containsKey(lap.id)) {
      return _analysisCache[lap.id]!;
    }

    // Load frames
    final frames = await _store.getFramesForLap(lap.id!);
    if (frames.isEmpty) {
      throw StateError('No frames found for lap ${lap.id}');
    }

    // Build traces
    final speedTrace = <TracePoint>[];
    final throttleTrace = <TracePoint>[];
    final brakeTrace = <TracePoint>[];
    final steeringTrace = <TracePoint>[];
    final events = <LapEvent>[];

    // Metrics accumulators
    double totalSpeed = 0;
    int maxSpeed = 0;
    int minSpeed = 999;
    int fullThrottleFrames = 0;
    int coastingFrames = 0;
    int brakingFrames = 0;
    int brakeApplications = 0;
    int gearShifts = 0;
    double fullThrottleDistance = 0;
    double totalSteeringChange = 0;
    double totalThrottleChange = 0;

    int lastGear = 0;
    bool wasBraking = false;
    bool wasFullThrottle = false;
    double lastSteering = 0;
    double lastThrottle = 0;
    double lastDistance = 0;

    for (int i = 0; i < frames.length; i++) {
      final frame = frames[i];
      final distance = frame.lapDistance;

      // Build traces
      speedTrace.add(TracePoint(distance, frame.speed.toDouble()));
      throttleTrace.add(TracePoint(distance, frame.throttle));
      brakeTrace.add(TracePoint(distance, frame.brake));
      steeringTrace.add(TracePoint(distance, frame.steering));

      // Speed stats
      totalSpeed += frame.speed;
      if (frame.speed > maxSpeed) maxSpeed = frame.speed;
      if (frame.speed < minSpeed && frame.speed > 0) minSpeed = frame.speed;

      // Throttle/brake categorization
      if (frame.throttle > 0.95) {
        fullThrottleFrames++;
        fullThrottleDistance += (distance - lastDistance).abs();

        if (!wasFullThrottle) {
          events.add(LapEvent(
            type: LapEventType.fullThrottle,
            distance: distance,
            value: frame.throttle,
          ));
        }
        wasFullThrottle = true;
      } else {
        wasFullThrottle = false;

        if (frame.throttle < 0.1 && frame.brake < 0.1) {
          coastingFrames++;
        }
      }

      if (frame.brake > 0.1) {
        brakingFrames++;

        if (!wasBraking) {
          brakeApplications++;
          events.add(LapEvent(
            type: LapEventType.brakePoint,
            distance: distance,
            value: frame.brake,
            description: 'Brake at ${frame.speed} km/h',
          ));
        }
        wasBraking = true;
      } else {
        wasBraking = false;
      }

      // Gear shifts
      if (frame.gear != lastGear && lastGear != 0) {
        gearShifts++;
        events.add(LapEvent(
          type: LapEventType.gearShift,
          distance: distance,
          value: frame.gear.toDouble(),
          description: '$lastGear → ${frame.gear}',
        ));
      }
      lastGear = frame.gear;

      // Smoothness calculation (sum of absolute changes)
      if (i > 0) {
        totalSteeringChange += (frame.steering - lastSteering).abs();
        totalThrottleChange += (frame.throttle - lastThrottle).abs();
      }
      lastSteering = frame.steering;
      lastThrottle = frame.throttle;
      lastDistance = distance;

      // DRS detection
      if (frame.drs == 1 && (i == 0 || frames[i - 1].drs == 0)) {
        events.add(LapEvent(
          type: LapEventType.drsOpen,
          distance: distance,
          value: 1,
        ));
      } else if (frame.drs == 0 && i > 0 && frames[i - 1].drs == 1) {
        events.add(LapEvent(
          type: LapEventType.drsClose,
          distance: distance,
          value: 0,
        ));
      }
    }

    // Compute final metrics
    final totalFrames = frames.length;
    final trackLength = frames.last.lapDistance;

    // Smoothness: inverse of average change, normalized to 0-100
    // Lower change = higher smoothness
    final avgSteeringChange = totalSteeringChange / totalFrames;
    final avgThrottleChange = totalThrottleChange / totalFrames;
    final steeringSmoothness = _normalizeSmoothnessScore(avgSteeringChange);
    final throttleSmoothness = _normalizeSmoothnessScore(avgThrottleChange);

    final metrics = LapMetrics(
      avgSpeed: totalSpeed / totalFrames,
      maxSpeed: maxSpeed,
      minSpeed: minSpeed,
      fullThrottlePercent: (fullThrottleFrames / totalFrames) * 100,
      coastingPercent: (coastingFrames / totalFrames) * 100,
      brakingPercent: (brakingFrames / totalFrames) * 100,
      steeringSmoothness: steeringSmoothness,
      throttleSmoothness: throttleSmoothness,
      brakeApplications: brakeApplications,
      gearShifts: gearShifts,
      fullThrottleDistance: (fullThrottleDistance / trackLength) * 100,
    );

    final analysis = LapAnalysis(
      lapId: lap.id!,
      lapNumber: lap.lapNumber,
      lapTimeMs: lap.lapTimeMs,
      trackLength: trackLength,
      speedTrace: speedTrace,
      throttleTrace: throttleTrace,
      brakeTrace: brakeTrace,
      steeringTrace: steeringTrace,
      events: events,
      metrics: metrics,
    );

    // Cache result
    _analysisCache[lap.id!] = analysis;

    return analysis;
  }

  /// Compare two laps (reference vs compared).
  ///
  /// The reference lap is typically the best lap.
  /// Positive delta means compared lap is slower.
  Future<LapComparison> compareLaps(
    StoredLap referenceLap,
    StoredLap comparedLap,
  ) async {
    final refAnalysis = await analyzeLap(referenceLap);
    final cmpAnalysis = await analyzeLap(comparedLap);

    // Create uniform distance grid for comparison
    final gridSize = 100; // 100 points around the track
    final trackLength =
        math.max(refAnalysis.trackLength, cmpAnalysis.trackLength);
    final distanceStep = trackLength / gridSize;

    final deltaTrace = <TracePoint>[];
    final timeDeltaTrace = <TracePoint>[];
    final speedDeltaTrace = <TracePoint>[];

    for (int i = 0; i < gridSize; i++) {
      final distance = i * distanceStep;

      // Interpolate speed at this distance for both laps
      final refSpeed = _interpolateAtDistance(refAnalysis.speedTrace, distance);
      final cmpSpeed = _interpolateAtDistance(cmpAnalysis.speedTrace, distance);

      // Speed delta (positive = compared is slower)
      final speedDelta = cmpSpeed - refSpeed;
      speedDeltaTrace.add(TracePoint(distance, speedDelta));

      // Time delta estimation
      // Time = Distance / Speed, so delta time at this segment
      final segmentLength = distanceStep;
      final refTime = refSpeed > 0 ? segmentLength / (refSpeed / 3.6) : 0;
      final cmpTime = cmpSpeed > 0 ? segmentLength / (cmpSpeed / 3.6) : 0;
      final timeDelta = cmpTime - refTime;

      // Cumulative time delta
      final prevTimeDelta =
          timeDeltaTrace.isNotEmpty ? timeDeltaTrace.last.value : 0.0;
      timeDeltaTrace.add(TracePoint(distance, prevTimeDelta + timeDelta));

      // General delta (using speed for now)
      deltaTrace.add(TracePoint(distance, speedDelta));
    }

    // Build sector comparison
    final sectors = <SectorComparison>[
      SectorComparison(
        sector: 1,
        referenceMs: referenceLap.sector1Ms,
        comparedMs: comparedLap.sector1Ms,
        differenceMs: comparedLap.sector1Ms - referenceLap.sector1Ms,
      ),
      SectorComparison(
        sector: 2,
        referenceMs: referenceLap.sector2Ms,
        comparedMs: comparedLap.sector2Ms,
        differenceMs: comparedLap.sector2Ms - referenceLap.sector2Ms,
      ),
      SectorComparison(
        sector: 3,
        referenceMs: referenceLap.sector3Ms,
        comparedMs: comparedLap.sector3Ms,
        differenceMs: comparedLap.sector3Ms - referenceLap.sector3Ms,
      ),
    ];

    final summary = ComparisonSummary(
      timeDifferenceMs: comparedLap.lapTimeMs - referenceLap.lapTimeMs,
      maxSpeedDiff: refAnalysis.metrics.maxSpeed -
          cmpAnalysis.metrics.maxSpeed.toDouble(),
      avgSpeedDiff: refAnalysis.metrics.avgSpeed - cmpAnalysis.metrics.avgSpeed,
      sectors: sectors,
    );

    return LapComparison(
      referenceLap: refAnalysis,
      comparedLap: cmpAnalysis,
      deltaTrace: deltaTrace,
      timeDeltaTrace: timeDeltaTrace,
      speedDeltaTrace: speedDeltaTrace,
      summary: summary,
    );
  }

  /// Analyze consistency across all laps in a session.
  Future<ConsistencyAnalysis> analyzeConsistency(int sessionId) async {
    final laps = await _store.getLapsForSession(sessionId);

    // Filter valid laps only
    final validLaps = laps.where((l) => l.isValid && l.lapTimeMs > 0).toList();

    if (validLaps.isEmpty) {
      return ConsistencyAnalysis(
        lapTimes: [],
        mean: 0,
        stdDev: 0,
        consistencyScore: 0,
        bestLapTime: 0,
        worstLapTime: 0,
        theoreticalBest: 0,
        gapToTheoretical: 0,
      );
    }

    final lapTimes = validLaps.map((l) => l.lapTimeMs).toList();

    // Calculate mean
    final sum = lapTimes.reduce((a, b) => a + b);
    final mean = sum / lapTimes.length;

    // Calculate standard deviation
    final squaredDiffs = lapTimes.map((t) => math.pow(t - mean, 2));
    final variance = squaredDiffs.reduce((a, b) => a + b) / lapTimes.length;
    final stdDev = math.sqrt(variance);

    // Coefficient of variation (lower = more consistent)
    // Invert and scale to 0-100 for "consistency score"
    final cv = (stdDev / mean) * 100; // as percentage
    final consistencyScore =
        math.max(0.0, 100 - cv * 10); // Higher = more consistent

    // Best sectors
    int bestS1 = validLaps.first.sector1Ms;
    int bestS2 = validLaps.first.sector2Ms;
    int bestS3 = validLaps.first.sector3Ms;

    for (final lap in validLaps) {
      if (lap.sector1Ms > 0 && lap.sector1Ms < bestS1) bestS1 = lap.sector1Ms;
      if (lap.sector2Ms > 0 && lap.sector2Ms < bestS2) bestS2 = lap.sector2Ms;
      if (lap.sector3Ms > 0 && lap.sector3Ms < bestS3) bestS3 = lap.sector3Ms;
    }

    final theoreticalBest = bestS1 + bestS2 + bestS3;
    final bestLapTime = lapTimes.reduce(math.min);
    final gapToTheoretical = bestLapTime - theoreticalBest;

    return ConsistencyAnalysis(
      lapTimes: lapTimes,
      mean: mean,
      stdDev: stdDev,
      consistencyScore: consistencyScore,
      bestLapTime: bestLapTime,
      worstLapTime: lapTimes.reduce(math.max),
      theoreticalBest: theoreticalBest,
      gapToTheoretical: gapToTheoretical,
    );
  }

  /// Downsample a trace for efficient chart rendering.
  ///
  /// Uses Largest-Triangle-Three-Buckets algorithm for visually accurate
  /// downsampling that preserves important features.
  List<TracePoint> downsampleTrace(List<TracePoint> trace, int targetPoints) {
    if (trace.length <= targetPoints) return trace;

    final result = <TracePoint>[trace.first];
    final bucketSize = (trace.length - 2) / (targetPoints - 2);

    for (int i = 0; i < targetPoints - 2; i++) {
      final bucketStart = ((i) * bucketSize + 1).floor();
      final bucketEnd =
          ((i + 1) * bucketSize + 1).floor().clamp(0, trace.length);

      // Find point with largest triangle area
      double maxArea = -1;
      int maxIndex = bucketStart;

      final prevPoint = result.last;
      final nextBucketStart =
          ((i + 1) * bucketSize + 1).floor().clamp(0, trace.length);
      final nextBucketEnd =
          ((i + 2) * bucketSize + 1).floor().clamp(0, trace.length);

      // Average of next bucket (for triangle calculation)
      double avgX = 0, avgY = 0;
      for (int j = nextBucketStart;
          j < nextBucketEnd && j < trace.length;
          j++) {
        avgX += trace[j].distance;
        avgY += trace[j].value;
      }
      final count = nextBucketEnd - nextBucketStart;
      if (count > 0) {
        avgX /= count;
        avgY /= count;
      }

      for (int j = bucketStart; j < bucketEnd && j < trace.length; j++) {
        final area =
            ((prevPoint.distance - avgX) * (trace[j].value - prevPoint.value) -
                        (prevPoint.distance - trace[j].distance) *
                            (avgY - prevPoint.value))
                    .abs() /
                2;

        if (area > maxArea) {
          maxArea = area;
          maxIndex = j;
        }
      }

      result.add(trace[maxIndex]);
    }

    result.add(trace.last);
    return result;
  }

  /// Clear analysis cache
  void clearCache() {
    _analysisCache.clear();
  }

  // ---------------------------------------------------------------------------
  // Private helpers
  // ---------------------------------------------------------------------------

  /// Normalize smoothness score to 0-100 range
  double _normalizeSmoothnessScore(double avgChange) {
    // Typical average change is 0.01 to 0.1
    // Map inversely to 0-100 scale
    final rawScore = 1.0 - (avgChange * 10).clamp(0.0, 1.0);
    return (rawScore * 100).clamp(0.0, 100.0);
  }

  /// Interpolate value at specific distance using linear interpolation
  double _interpolateAtDistance(List<TracePoint> trace, double distance) {
    if (trace.isEmpty) return 0;
    if (distance <= trace.first.distance) return trace.first.value;
    if (distance >= trace.last.distance) return trace.last.value;

    // Binary search for surrounding points
    int low = 0;
    int high = trace.length - 1;

    while (low < high - 1) {
      final mid = (low + high) ~/ 2;
      if (trace[mid].distance <= distance) {
        low = mid;
      } else {
        high = mid;
      }
    }

    // Linear interpolation
    final p1 = trace[low];
    final p2 = trace[high];
    final t = (distance - p1.distance) / (p2.distance - p1.distance);
    return p1.value + t * (p2.value - p1.value);
  }
}

// =============================================================================
// HELPER: Format time values
// =============================================================================

/// Format milliseconds as M:SS.mmm
String formatLapTime(int ms) {
  if (ms <= 0) return '--:--.---';
  final mins = ms ~/ 60000;
  final secs = (ms % 60000) / 1000;
  return '$mins:${secs.toStringAsFixed(3).padLeft(6, '0')}';
}

/// Format milliseconds as +/-S.mmm
String formatDelta(int ms) {
  final prefix = ms >= 0 ? '+' : '';
  final secs = ms / 1000;
  return '$prefix${secs.toStringAsFixed(3)}';
}
