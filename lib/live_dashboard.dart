// =============================================================================
// F1 25 Live Telemetry Dashboard
// =============================================================================
//
// A real-time telemetry dashboard optimized for Android tablets in landscape.
// Designed for smooth 30Hz updates with minimal widget rebuilds.
//
// STATE MANAGEMENT CHOICE: ValueNotifier + ValueListenableBuilder
// ----------------------------------------------------------------
// Why this over Riverpod/Bloc for this use case:
//
// 1. GRANULAR REBUILDS: Each telemetry value (speed, RPM, etc.) has its own
//    ValueNotifier, so only the specific widget listening to that value
//    rebuilds when it changes. No cascading rebuilds.
//
// 2. MINIMAL OVERHEAD: At 30Hz (33ms per frame), we need the fastest possible
//    state propagation. ValueNotifier has near-zero overhead compared to
//    stream-based solutions.
//
// 3. NO DEPENDENCIES: Keeps the dashboard self-contained without requiring
//    additional packages for state management.
//
// 4. EASY INTEGRATION: The TelemetryNotifier class can be easily wrapped
//    by Riverpod providers if the app architecture requires it later.
//
// WIDGET TREE:
// ------------
//   LiveDashboard (StatefulWidget)
//   └── Scaffold
//       └── SafeArea
//           └── Row (main layout)
//               ├── Left Column (flex: 2)
//               │   ├── SpeedGauge (circular, large)
//               │   └── LapDeltaDisplay
//               ├── Center Column (flex: 3)
//               │   ├── GearIndicator (large text)
//               │   ├── RPMBar (horizontal with rev lights)
//               │   └── Row
//               │       ├── ThrottleBar (vertical, green)
//               │       └── BrakeBar (vertical, red)
//               └── Right Column (flex: 2)
//                   ├── ERS Bar (vertical with percentage)
//                   ├── DRS Indicator
//                   └── TyreTemps (4 corner display)
//
// PERFORMANCE OPTIMIZATIONS:
// --------------------------
// 1. RepaintBoundary around each major component
// 2. const constructors where possible
// 3. ValueListenableBuilder for surgical rebuilds
// 4. CustomPainter for gauges (GPU-accelerated)
// 5. Throttled updates via frame limiting
//
// =============================================================================

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'f1_packet_parser.dart';

// =============================================================================
// TELEMETRY NOTIFIER - Reactive State Container
// =============================================================================

/// Reactive state container for telemetry data.
///
/// Uses individual [ValueNotifier]s for each telemetry value to enable
/// granular widget rebuilds. Only widgets listening to a specific value
/// will rebuild when that value changes.
class TelemetryNotifier {
  // Core telemetry values
  final speed = ValueNotifier<int>(0);
  final rpm = ValueNotifier<int>(0);
  final maxRpm = ValueNotifier<int>(15000);
  final gear = ValueNotifier<int>(0);
  final throttle = ValueNotifier<double>(0.0);
  final brake = ValueNotifier<double>(0.0);
  final steering = ValueNotifier<double>(0.0);

  // Timing
  final currentLapTime = ValueNotifier<double>(0.0);
  final lastLapTime = ValueNotifier<double>(0.0);
  final bestLapTime = ValueNotifier<double>(0.0);
  final lapDelta = ValueNotifier<double>(0.0); // vs best lap
  final currentLapNum = ValueNotifier<int>(0);
  final position = ValueNotifier<int>(0);

  // ERS & DRS
  final ersPercent = ValueNotifier<double>(0.0);
  final ersDeployMode = ValueNotifier<int>(0);
  final drsActive = ValueNotifier<bool>(false);
  final drsAvailable = ValueNotifier<bool>(false);

  // Tyres (surface temps in Celsius)
  final tyreTempFL = ValueNotifier<int>(80);
  final tyreTempFR = ValueNotifier<int>(80);
  final tyreTempRL = ValueNotifier<int>(80);
  final tyreTempRR = ValueNotifier<int>(80);

  // Rev lights (0-100 percentage)
  final revLightsPercent = ValueNotifier<int>(0);

  // Connection status
  final isConnected = ValueNotifier<bool>(false);
  final packetsPerSecond = ValueNotifier<double>(0.0);

  /// Update from a [TelemetryFrame]
  void updateFromFrame(TelemetryFrame frame) {
    // Only update if value changed to avoid unnecessary notifications
    _updateIfChanged(speed, frame.speed);
    _updateIfChanged(rpm, frame.rpm);
    _updateIfChanged(gear, frame.gear);
    _updateIfChanged(throttle, frame.throttle);
    _updateIfChanged(brake, frame.brake);
    _updateIfChanged(steering, frame.steering);

    _updateIfChanged(currentLapTime, frame.currentLapTime);
    _updateIfChanged(lastLapTime, frame.lastLapTime);
    _updateIfChanged(bestLapTime, frame.bestLapTime);
    _updateIfChanged(currentLapNum, frame.currentLapNum);
    _updateIfChanged(position, frame.position);

    // Calculate lap delta (current - best, negative = faster)
    if (frame.bestLapTime > 0 && frame.currentLapTime > 0) {
      final delta = frame.currentLapTime - frame.bestLapTime;
      _updateIfChanged(lapDelta, delta);
    }

    // ERS (max ~4MJ = 4,000,000 Joules)
    const maxErsEnergy = 4000000.0;
    final ersPercentValue =
        (frame.ersStoreEnergy / maxErsEnergy * 100).clamp(0.0, 100.0);
    _updateIfChanged(ersPercent, ersPercentValue);
    _updateIfChanged(ersDeployMode, frame.ersDeployMode);

    _updateIfChanged(drsActive, frame.drs == 1);
    _updateIfChanged(drsAvailable, frame.drsAllowed == 1);

    _updateIfChanged(tyreTempFL, frame.tyreTempFL);
    _updateIfChanged(tyreTempFR, frame.tyreTempFR);
    _updateIfChanged(tyreTempRL, frame.tyreTempRL);
    _updateIfChanged(tyreTempRR, frame.tyreTempRR);

    _updateIfChanged(revLightsPercent, frame.revLightsPercent);
  }

  void _updateIfChanged<T>(ValueNotifier<T> notifier, T newValue) {
    if (notifier.value != newValue) {
      notifier.value = newValue;
    }
  }

  void dispose() {
    speed.dispose();
    rpm.dispose();
    maxRpm.dispose();
    gear.dispose();
    throttle.dispose();
    brake.dispose();
    steering.dispose();
    currentLapTime.dispose();
    lastLapTime.dispose();
    bestLapTime.dispose();
    lapDelta.dispose();
    currentLapNum.dispose();
    position.dispose();
    ersPercent.dispose();
    ersDeployMode.dispose();
    drsActive.dispose();
    drsAvailable.dispose();
    tyreTempFL.dispose();
    tyreTempFR.dispose();
    tyreTempRL.dispose();
    tyreTempRR.dispose();
    revLightsPercent.dispose();
    isConnected.dispose();
    packetsPerSecond.dispose();
  }
}

// =============================================================================
// LIVE DASHBOARD - Main Widget
// =============================================================================

/// Main live telemetry dashboard widget.
///
/// Displays real-time F1 telemetry data in a tablet-optimized landscape layout.
class LiveDashboard extends StatefulWidget {
  /// External telemetry notifier (for integration with service layer)
  final TelemetryNotifier? telemetryNotifier;

  const LiveDashboard({
    super.key,
    this.telemetryNotifier,
  });

  @override
  State<LiveDashboard> createState() => _LiveDashboardState();
}

class _LiveDashboardState extends State<LiveDashboard> {
  late final TelemetryNotifier _telemetry;
  late final bool _ownsNotifier;

  @override
  void initState() {
    super.initState();

    // Use provided notifier or create our own
    if (widget.telemetryNotifier != null) {
      _telemetry = widget.telemetryNotifier!;
      _ownsNotifier = false;
    } else {
      _telemetry = TelemetryNotifier();
      _ownsNotifier = true;
    }

    // Force landscape orientation for tablet dashboard
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);

    // Immersive mode for full-screen dashboard
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    if (_ownsNotifier) {
      _telemetry.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // LEFT COLUMN: Speed + Lap Delta
              Expanded(
                flex: 2,
                child: _buildLeftColumn(),
              ),

              const SizedBox(width: 16),

              // CENTER COLUMN: Gear + RPM + Pedals
              Expanded(
                flex: 3,
                child: _buildCenterColumn(),
              ),

              const SizedBox(width: 16),

              // RIGHT COLUMN: ERS + DRS + Tyres
              Expanded(
                flex: 2,
                child: _buildRightColumn(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeftColumn() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Speed Gauge (large, circular)
        Expanded(
          flex: 3,
          child: RepaintBoundary(
            child: SpeedGauge(
              speedNotifier: _telemetry.speed,
              maxSpeed: 360,
            ),
          ),
        ),

        const SizedBox(height: 12),

        // Lap Delta Display
        Expanded(
          flex: 1,
          child: RepaintBoundary(
            child: LapDeltaDisplay(
              deltaNotifier: _telemetry.lapDelta,
              lapNumNotifier: _telemetry.currentLapNum,
              positionNotifier: _telemetry.position,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCenterColumn() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Gear Indicator (large)
        Expanded(
          flex: 2,
          child: RepaintBoundary(
            child: GearIndicator(
              gearNotifier: _telemetry.gear,
            ),
          ),
        ),

        const SizedBox(height: 6),

        // RPM Bar with Rev Lights
        SizedBox(
          height: 56,
          child: RepaintBoundary(
            child: RPMBar(
              rpmNotifier: _telemetry.rpm,
              maxRpmNotifier: _telemetry.maxRpm,
              revLightsNotifier: _telemetry.revLightsPercent,
            ),
          ),
        ),

        const SizedBox(height: 12),

        // Throttle & Brake Bars
        Expanded(
          flex: 2,
          child: Row(
            children: [
              Expanded(
                child: RepaintBoundary(
                  child: PedalBar(
                    valueNotifier: _telemetry.throttle,
                    label: 'THR',
                    color: const Color(0xFF00E676),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: RepaintBoundary(
                  child: PedalBar(
                    valueNotifier: _telemetry.brake,
                    label: 'BRK',
                    color: const Color(0xFFFF1744),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightColumn() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ERS Bar
        Expanded(
          flex: 2,
          child: RepaintBoundary(
            child: ERSBar(
              ersPercentNotifier: _telemetry.ersPercent,
              deployModeNotifier: _telemetry.ersDeployMode,
            ),
          ),
        ),

        const SizedBox(height: 12),

        // DRS Indicator
        SizedBox(
          height: 50,
          child: RepaintBoundary(
            child: DRSIndicator(
              drsActiveNotifier: _telemetry.drsActive,
              drsAvailableNotifier: _telemetry.drsAvailable,
            ),
          ),
        ),

        const SizedBox(height: 12),

        // Tyre Temps
        Expanded(
          flex: 2,
          child: RepaintBoundary(
            child: TyreTempsDisplay(
              flNotifier: _telemetry.tyreTempFL,
              frNotifier: _telemetry.tyreTempFR,
              rlNotifier: _telemetry.tyreTempRL,
              rrNotifier: _telemetry.tyreTempRR,
            ),
          ),
        ),

        // Connection status (small indicator)
        const SizedBox(height: 8),
        _buildConnectionStatus(),
      ],
    );
  }

  Widget _buildConnectionStatus() {
    return ValueListenableBuilder<bool>(
      valueListenable: _telemetry.isConnected,
      builder: (context, connected, _) {
        return ValueListenableBuilder<double>(
          valueListenable: _telemetry.packetsPerSecond,
          builder: (context, pps, _) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: connected
                    ? const Color(0xFF1B5E20).withOpacity(0.3)
                    : const Color(0xFFB71C1C).withOpacity(0.3),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: connected
                          ? const Color(0xFF00E676)
                          : const Color(0xFFFF1744),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    connected ? '${pps.toStringAsFixed(0)} Hz' : 'OFFLINE',
                    style: TextStyle(
                      color: connected
                          ? const Color(0xFF00E676)
                          : const Color(0xFFFF1744),
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

// =============================================================================
// SPEED GAUGE - Circular gauge with needle
// =============================================================================

class SpeedGauge extends StatelessWidget {
  final ValueNotifier<int> speedNotifier;
  final int maxSpeed;

  const SpeedGauge({
    super.key,
    required this.speedNotifier,
    this.maxSpeed = 360,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: speedNotifier,
      builder: (context, speed, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth, constraints.maxHeight);
            return Center(
              child: SizedBox(
                width: size,
                height: size,
                child: CustomPaint(
                  painter: _SpeedGaugePainter(
                    speed: speed,
                    maxSpeed: maxSpeed,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          speed.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 72,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                        const Text(
                          'KM/H',
                          style: TextStyle(
                            color: Colors.grey,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _SpeedGaugePainter extends CustomPainter {
  final int speed;
  final int maxSpeed;

  _SpeedGaugePainter({required this.speed, required this.maxSpeed});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 20;

    // Arc spans 270 degrees (from 135° to 405°)
    const startAngle = 135 * math.pi / 180;
    const sweepAngle = 270 * math.pi / 180;

    // Background arc
    final bgPaint = Paint()
      ..color = const Color(0xFF2A2A2A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      bgPaint,
    );

    // Value arc with gradient
    final valueRatio = (speed / maxSpeed).clamp(0.0, 1.0);
    final valueSweep = sweepAngle * valueRatio;

    // Color based on speed
    Color arcColor;
    if (valueRatio < 0.6) {
      arcColor = const Color(0xFF00E676); // Green
    } else if (valueRatio < 0.85) {
      arcColor = const Color(0xFFFFEB3B); // Yellow
    } else {
      arcColor = const Color(0xFFFF1744); // Red
    }

    final valuePaint = Paint()
      ..color = arcColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      valueSweep,
      false,
      valuePaint,
    );

    // Tick marks
    final tickPaint = Paint()
      ..color = Colors.grey[600]!
      ..strokeWidth = 2;

    for (int i = 0; i <= 36; i++) {
      final angle = startAngle + (sweepAngle * i / 36);
      final isMajor = i % 6 == 0;
      final innerR = radius - (isMajor ? 30 : 20);
      final outerR = radius - 5;

      canvas.drawLine(
        Offset(
          center.dx + innerR * math.cos(angle),
          center.dy + innerR * math.sin(angle),
        ),
        Offset(
          center.dx + outerR * math.cos(angle),
          center.dy + outerR * math.sin(angle),
        ),
        tickPaint..strokeWidth = isMajor ? 3 : 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedGaugePainter oldDelegate) {
    return speed != oldDelegate.speed;
  }
}

// =============================================================================
// RPM BAR - Horizontal bar with rev lights
// =============================================================================

class RPMBar extends StatelessWidget {
  final ValueNotifier<int> rpmNotifier;
  final ValueNotifier<int> maxRpmNotifier;
  final ValueNotifier<int> revLightsNotifier;

  const RPMBar({
    super.key,
    required this.rpmNotifier,
    required this.maxRpmNotifier,
    required this.revLightsNotifier,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Rev lights row
        SizedBox(
          height: 20,
          child: ValueListenableBuilder<int>(
            valueListenable: revLightsNotifier,
            builder: (context, percent, _) {
              return LayoutBuilder(
                builder: (context, constraints) {
                  // Calculate dynamic width for each light
                  const int numLights = 15;
                  const double horizontalMargin = 2.0;
                  final double totalMargin = numLights * horizontalMargin * 2;
                  final double availableWidth =
                      constraints.maxWidth - totalMargin;
                  final double lightWidth =
                      (availableWidth / numLights).clamp(8.0, 16.0);

                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(numLights, (i) {
                      final lit = (percent / 100 * numLights) > i;
                      Color color;
                      if (i < 5) {
                        color = lit
                            ? const Color(0xFF00E676)
                            : const Color(0xFF1B3D1B);
                      } else if (i < 10) {
                        color = lit
                            ? const Color(0xFFFFEB3B)
                            : const Color(0xFF3D3D1B);
                      } else {
                        color = lit
                            ? const Color(0xFFFF1744)
                            : const Color(0xFF3D1B1B);
                      }
                      return Flexible(
                        child: Container(
                          width: lightWidth,
                          height: lightWidth,
                          margin: const EdgeInsets.symmetric(
                              horizontal: horizontalMargin),
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: lit
                                ? [
                                    BoxShadow(
                                        color: color,
                                        blurRadius: 8,
                                        spreadRadius: 1)
                                  ]
                                : null,
                          ),
                        ),
                      );
                    }),
                  );
                },
              );
            },
          ),
        ),

        const SizedBox(height: 8),

        // RPM bar
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: rpmNotifier,
            builder: (context, rpm, _) {
              return ValueListenableBuilder<int>(
                valueListenable: maxRpmNotifier,
                builder: (context, maxRpm, _) {
                  final ratio = (rpm / maxRpm).clamp(0.0, 1.0);
                  return Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1A1A),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Stack(
                      children: [
                        FractionallySizedBox(
                          widthFactor: ratio,
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: ratio > 0.85
                                    ? [
                                        const Color(0xFF00E676),
                                        const Color(0xFFFFEB3B),
                                        const Color(0xFFFF1744),
                                      ]
                                    : ratio > 0.6
                                        ? [
                                            const Color(0xFF00E676),
                                            const Color(0xFFFFEB3B),
                                          ]
                                        : [
                                            const Color(0xFF00E676),
                                            const Color(0xFF00C853),
                                          ],
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            rpm.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// GEAR INDICATOR - Large central gear display
// =============================================================================

class GearIndicator extends StatelessWidget {
  final ValueNotifier<int> gearNotifier;

  const GearIndicator({super.key, required this.gearNotifier});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: gearNotifier,
      builder: (context, gear, _) {
        String gearText;
        if (gear == -1) {
          gearText = 'R';
        } else if (gear == 0) {
          gearText = 'N';
        } else {
          gearText = gear.toString();
        }

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFF3A3A3A),
              width: 2,
            ),
          ),
          child: Center(
            child: Text(
              gearText,
              style: TextStyle(
                color: gear == 0
                    ? Colors.grey
                    : gear == -1
                        ? Colors.red
                        : Colors.white,
                fontSize: 120,
                fontWeight: FontWeight.bold,
                fontFamily: 'monospace',
              ),
            ),
          ),
        );
      },
    );
  }
}

// =============================================================================
// PEDAL BAR - Vertical bar for throttle/brake
// =============================================================================

class PedalBar extends StatelessWidget {
  final ValueNotifier<double> valueNotifier;
  final String label;
  final Color color;

  const PedalBar({
    super.key,
    required this.valueNotifier,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ValueListenableBuilder<double>(
            valueListenable: valueNotifier,
            builder: (context, value, _) {
              return Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withOpacity(0.3)),
                ),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    FractionallySizedBox(
                      heightFactor: value.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(6),
                          boxShadow: [
                            BoxShadow(
                              color: color.withOpacity(0.5),
                              blurRadius: 10,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      child: Text(
                        '${(value * 100).toInt()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// ERS BAR - Energy recovery system display
// =============================================================================

class ERSBar extends StatelessWidget {
  final ValueNotifier<double> ersPercentNotifier;
  final ValueNotifier<int> deployModeNotifier;

  const ERSBar({
    super.key,
    required this.ersPercentNotifier,
    required this.deployModeNotifier,
  });

  static const _modeLabels = ['NONE', 'MED', 'HOT', 'OVT'];
  static const _modeColors = [
    Color(0xFF616161),
    Color(0xFF00BCD4),
    Color(0xFFFFEB3B),
    Color(0xFFFF1744),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Text(
          'ERS',
          style: TextStyle(
            color: Color(0xFF00BCD4),
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ValueListenableBuilder<double>(
            valueListenable: ersPercentNotifier,
            builder: (context, percent, _) {
              return Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A1A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFF00BCD4).withOpacity(0.3),
                  ),
                ),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    FractionallySizedBox(
                      heightFactor: (percent / 100).clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Color(0xFF00BCD4),
                              Color(0xFF00E5FF),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      child: Text(
                        '${percent.toInt()}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<int>(
          valueListenable: deployModeNotifier,
          builder: (context, mode, _) {
            final index = mode.clamp(0, 3);
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: _modeColors[index].withOpacity(0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                _modeLabels[index],
                style: TextStyle(
                  color: _modeColors[index],
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

// =============================================================================
// DRS INDICATOR
// =============================================================================

class DRSIndicator extends StatelessWidget {
  final ValueNotifier<bool> drsActiveNotifier;
  final ValueNotifier<bool> drsAvailableNotifier;

  const DRSIndicator({
    super.key,
    required this.drsActiveNotifier,
    required this.drsAvailableNotifier,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: drsActiveNotifier,
      builder: (context, active, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: drsAvailableNotifier,
          builder: (context, available, _) {
            Color bgColor;
            Color textColor;

            if (active) {
              bgColor = const Color(0xFF00E676);
              textColor = Colors.black;
            } else if (available) {
              bgColor = const Color(0xFF00E676).withOpacity(0.3);
              textColor = const Color(0xFF00E676);
            } else {
              bgColor = const Color(0xFF1A1A1A);
              textColor = Colors.grey[600]!;
            }

            return Container(
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: const Color(0xFF00E676).withOpacity(0.5),
                          blurRadius: 15,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: Text(
                  'DRS',
                  style: TextStyle(
                    color: textColor,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// =============================================================================
// TYRE TEMPS DISPLAY - 4-corner temperature display
// =============================================================================

class TyreTempsDisplay extends StatelessWidget {
  final ValueNotifier<int> flNotifier;
  final ValueNotifier<int> frNotifier;
  final ValueNotifier<int> rlNotifier;
  final ValueNotifier<int> rrNotifier;

  const TyreTempsDisplay({
    super.key,
    required this.flNotifier,
    required this.frNotifier,
    required this.rlNotifier,
    required this.rrNotifier,
  });

  Color _getTempColor(int temp) {
    if (temp < 70) return const Color(0xFF2196F3); // Cold (blue)
    if (temp < 85) return const Color(0xFF00E676); // Optimal (green)
    if (temp < 100) return const Color(0xFFFFEB3B); // Hot (yellow)
    return const Color(0xFFFF1744); // Overheating (red)
  }

  Widget _buildTyreCell(String label, ValueNotifier<int> notifier) {
    return ValueListenableBuilder<int>(
      valueListenable: notifier,
      builder: (context, temp, _) {
        final color = _getTempColor(temp);
        return Container(
          margin: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: color.withOpacity(0.2),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color, width: 2),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '$temp°',
                style: TextStyle(
                  color: color,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Text(
          'TYRES',
          style: TextStyle(
            color: Colors.grey,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _buildTyreCell('FL', flNotifier)),
              Expanded(child: _buildTyreCell('FR', frNotifier)),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _buildTyreCell('RL', rlNotifier)),
              Expanded(child: _buildTyreCell('RR', rrNotifier)),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// LAP DELTA DISPLAY
// =============================================================================

class LapDeltaDisplay extends StatelessWidget {
  final ValueNotifier<double> deltaNotifier;
  final ValueNotifier<int> lapNumNotifier;
  final ValueNotifier<int> positionNotifier;

  const LapDeltaDisplay({
    super.key,
    required this.deltaNotifier,
    required this.lapNumNotifier,
    required this.positionNotifier,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          // Position
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: positionNotifier,
              builder: (context, pos, _) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'POS',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    Text(
                      pos > 0 ? 'P$pos' : '--',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Delta
          Expanded(
            flex: 2,
            child: ValueListenableBuilder<double>(
              valueListenable: deltaNotifier,
              builder: (context, delta, _) {
                final isAhead = delta < 0;
                final color =
                    isAhead ? const Color(0xFF00E676) : const Color(0xFFFF1744);
                final prefix = isAhead ? '-' : '+';
                final absValue = delta.abs();

                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'DELTA',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    Text(
                      delta == 0
                          ? '--:--'
                          : '$prefix${absValue.toStringAsFixed(3)}',
                      style: TextStyle(
                        color: color,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                );
              },
            ),
          ),

          // Lap
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: lapNumNotifier,
              builder: (context, lap, _) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'LAP',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    Text(
                      lap > 0 ? lap.toString() : '--',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
