// =============================================================================
// F1 25 Analysis Screen
// =============================================================================
//
// Post-session telemetry analysis UI with interactive charts and comparisons.
//
// UI LAYOUT RATIONALE:
// --------------------
// The analysis screen is designed for tablet landscape mode with a three-panel
// layout similar to professional telemetry tools (MoTeC, ATLAS):
//
// ┌────────────────────────────────────────────────────────────────────────────┐
// │                         SESSION HEADER                                      │
// │  Track Name | Session Type | Date | Best Lap                               │
// ├─────────────┬──────────────────────────────────────────────────────────────┤
// │             │                                                               │
// │   LAP LIST  │                    TRACE CHARTS                              │
// │             │  ┌───────────────────────────────────────────────────────┐  │
// │  [Lap 1]    │  │                 Speed vs Distance                      │  │
// │  [Lap 2] ★  │  └───────────────────────────────────────────────────────┘  │
// │  [Lap 3]    │  ┌───────────────────────────────────────────────────────┐  │
// │  ...        │  │              Throttle / Brake Traces                   │  │
// │             │  └───────────────────────────────────────────────────────┘  │
// │             │                                                               │
// │  ────────   │  ┌──────────┬──────────┬──────────┐                        │
// │  METRICS    │  │ Sector 1 │ Sector 2 │ Sector 3 │  SECTOR COMPARISON      │
// │  Avg Speed  │  └──────────┴──────────┴──────────┘                        │
// │  Max Speed  │                                                               │
// │  ...        │  ┌─────────────────────────────────┐                        │
// │             │  │     CONSISTENCY METRICS          │                        │
// └─────────────┴──┴─────────────────────────────────┴────────────────────────┘
//
// PANEL BREAKDOWN:
// ----------------
// 1. SESSION HEADER: Quick session identification, best lap prominent
// 2. LAP LIST (left): Scrollable lap selection, star for best, color coding
// 3. TRACE CHARTS (center): Primary telemetry visualization
//    - Speed trace with optional comparison overlay
//    - Throttle/brake stacked or overlaid
// 4. SECTOR BARS (bottom-right): Quick sector comparison
// 5. METRICS PANEL: Numerical summary of selected lap(s)
//
// INTERACTION PATTERNS:
// ---------------------
// - Tap lap to select for analysis
// - Long-press lap to set as reference for comparison
// - Pinch-to-zoom on charts
// - Horizontal scroll synced across all trace charts
//
// =============================================================================

import 'package:flutter/material.dart';
import 'lap_store.dart';
import 'lap_analysis.dart';

// =============================================================================
// ANALYSIS SCREEN - Main container
// =============================================================================

class AnalysisScreen extends StatefulWidget {
  final TelemetrySession session;
  final LapStore store;

  const AnalysisScreen({
    super.key,
    required this.session,
    required this.store,
  });

  @override
  State<AnalysisScreen> createState() => _AnalysisScreenState();
}

class _AnalysisScreenState extends State<AnalysisScreen> {
  late final LapAnalyzer _analyzer;

  List<StoredLap> _laps = [];
  StoredLap? _selectedLap;
  StoredLap? _referenceLap;
  LapAnalysis? _selectedAnalysis;
  LapComparison? _comparison;
  ConsistencyAnalysis? _consistencyAnalysis;

  bool _isLoading = true;
  bool _showComparison = false;

  @override
  void initState() {
    super.initState();
    _analyzer = LapAnalyzer(widget.store);
    _loadSessionData();
  }

  Future<void> _loadSessionData() async {
    setState(() => _isLoading = true);

    try {
      // Load laps
      _laps = await widget.store.getLapsForSession(widget.session.id!);

      // Find best lap
      final bestLap = await widget.store.getBestLap(widget.session.id!);
      if (bestLap != null) {
        _referenceLap = bestLap;
        _selectedLap = bestLap;
        _selectedAnalysis = await _analyzer.analyzeLap(bestLap);
      } else if (_laps.isNotEmpty) {
        _selectedLap = _laps.first;
        _selectedAnalysis = await _analyzer.analyzeLap(_laps.first);
      }

      // Load consistency analysis
      _consistencyAnalysis = await _analyzer.analyzeConsistency(widget.session.id!);
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _selectLap(StoredLap lap) async {
    setState(() => _isLoading = true);

    try {
      _selectedLap = lap;
      _selectedAnalysis = await _analyzer.analyzeLap(lap);

      // Update comparison if enabled
      if (_showComparison && _referenceLap != null && lap.id != _referenceLap!.id) {
        _comparison = await _analyzer.compareLaps(_referenceLap!, lap);
      } else {
        _comparison = null;
      }
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _setReferenceLap(StoredLap lap) {
    setState(() {
      _referenceLap = lap;
      _showComparison = true;
    });

    // Recompute comparison if another lap is selected
    if (_selectedLap != null && _selectedLap!.id != lap.id) {
      _selectLap(_selectedLap!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        child: Column(
          children: [
            // Session Header
            _buildSessionHeader(),

            // Main content
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Lap List (left panel)
                        SizedBox(
                          width: 160,
                          child: _buildLapList(),
                        ),

                        // Divider
                        const VerticalDivider(
                          width: 1,
                          color: Color(0xFF2A2A2A),
                        ),

                        // Charts & Metrics (center/right)
                        Expanded(
                          child: _buildAnalysisContent(),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionHeader() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: Color(0xFF1A1A1A),
        border: Border(
          bottom: BorderSide(color: Color(0xFF2A2A2A)),
        ),
      ),
      child: Row(
        children: [
          // Back button
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: () => Navigator.of(context).pop(),
          ),

          const SizedBox(width: 16),

          // Track & session info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.session.trackName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  '${widget.session.sessionType.name.toUpperCase()} • '
                  '${_formatDate(widget.session.startedAt)}',
                  style: TextStyle(
                    color: Colors.grey[400],
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),

          // Best lap display
          if (_referenceLap != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF9C27B0).withOpacity(0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFF9C27B0).withOpacity(0.5),
                ),
              ),
              child: Column(
                children: [
                  const Text(
                    'BEST LAP',
                    style: TextStyle(
                      color: Color(0xFF9C27B0),
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _referenceLap!.formattedLapTime,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),

          const SizedBox(width: 16),

          // Toggle comparison mode
          FilterChip(
            label: const Text('Compare'),
            selected: _showComparison,
            onSelected: (selected) {
              setState(() => _showComparison = selected);
              if (selected && _selectedLap != null && _referenceLap != null) {
                _selectLap(_selectedLap!);
              }
            },
            selectedColor: const Color(0xFF1E88E5).withOpacity(0.3),
            checkmarkColor: const Color(0xFF1E88E5),
            labelStyle: TextStyle(
              color: _showComparison ? const Color(0xFF1E88E5) : Colors.grey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLapList() {
    return Container(
      color: const Color(0xFF121212),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Color(0xFF2A2A2A)),
              ),
            ),
            child: Row(
              children: [
                const Text(
                  'LAPS',
                  style: TextStyle(
                    color: Colors.grey,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                Text(
                  '${_laps.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),

          // Lap list
          Expanded(
            child: ListView.builder(
              itemCount: _laps.length,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemBuilder: (context, index) {
                final lap = _laps[index];
                final isSelected = _selectedLap?.id == lap.id;
                final isReference = _referenceLap?.id == lap.id;

                return _LapListTile(
                  lap: lap,
                  isSelected: isSelected,
                  isReference: isReference,
                  onTap: () => _selectLap(lap),
                  onLongPress: () => _setReferenceLap(lap),
                );
              },
            ),
          ),

          // Consistency summary
          if (_consistencyAnalysis != null) _buildConsistencySummary(),
        ],
      ),
    );
  }

  Widget _buildConsistencySummary() {
    final c = _consistencyAnalysis!;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: Color(0xFF1A1A1A),
        border: Border(
          top: BorderSide(color: Color(0xFF2A2A2A)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'CONSISTENCY',
            style: TextStyle(
              color: Colors.grey,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          _MetricRow(
            label: 'Score',
            value: '${c.consistencyScore.toStringAsFixed(0)}%',
            color: _getConsistencyColor(c.consistencyScore),
          ),
          _MetricRow(
            label: 'Std Dev',
            value: '${(c.stdDev / 1000).toStringAsFixed(2)}s',
          ),
          if (c.theoreticalBest > 0)
            _MetricRow(
              label: 'To Theory',
              value: '+${(c.gapToTheoretical / 1000).toStringAsFixed(3)}s',
              color: const Color(0xFFFFEB3B),
            ),
        ],
      ),
    );
  }

  Color _getConsistencyColor(double score) {
    if (score >= 80) return const Color(0xFF00E676);
    if (score >= 60) return const Color(0xFFFFEB3B);
    return const Color(0xFFFF5722);
  }

  Widget _buildAnalysisContent() {
    if (_selectedAnalysis == null) {
      return const Center(
        child: Text(
          'Select a lap to analyze',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Speed trace chart
          _buildChartCard(
            title: 'SPEED',
            subtitle: 'km/h vs Distance',
            height: 200,
            child: TraceChart(
              primaryTrace: _selectedAnalysis!.speedTrace,
              secondaryTrace: _comparison?.referenceLap.speedTrace,
              maxValue: 360,
              primaryColor: const Color(0xFF1E88E5),
              secondaryColor: const Color(0xFF9C27B0),
              showGrid: true,
              downsampleTo: 200,
              analyzer: _analyzer,
            ),
          ),

          const SizedBox(height: 16),

          // Throttle/Brake traces
          _buildChartCard(
            title: 'INPUTS',
            subtitle: 'Throttle & Brake',
            height: 150,
            child: DualTraceChart(
              throttleTrace: _selectedAnalysis!.throttleTrace,
              brakeTrace: _selectedAnalysis!.brakeTrace,
              analyzer: _analyzer,
            ),
          ),

          const SizedBox(height: 16),

          // Sector comparison & metrics row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Sector comparison
              Expanded(
                flex: 2,
                child: _buildSectorComparison(),
              ),

              const SizedBox(width: 16),

              // Key metrics
              Expanded(
                flex: 1,
                child: _buildMetricsCard(),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Delta trace (if comparing)
          if (_showComparison && _comparison != null)
            _buildChartCard(
              title: 'TIME DELTA',
              subtitle: 'vs ${_referenceLap!.formattedLapTime}',
              height: 120,
              child: DeltaChart(
                deltaTrace: _comparison!.timeDeltaTrace,
                analyzer: _analyzer,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChartCard({
    required String title,
    required String subtitle,
    required double height,
    required Widget child,
  }) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _buildSectorComparison() {
    if (_selectedLap == null) return const SizedBox.shrink();

    final sectors = [
      ('S1', _selectedLap!.sector1Ms, _referenceLap?.sector1Ms),
      ('S2', _selectedLap!.sector2Ms, _referenceLap?.sector2Ms),
      ('S3', _selectedLap!.sector3Ms, _referenceLap?.sector3Ms),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SECTORS',
            style: TextStyle(
              color: Colors.grey,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: sectors.map((s) {
              final (label, time, refTime) = s;
              final delta = refTime != null ? time - refTime : null;

              return Expanded(
                child: Column(
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: Colors.grey[600],
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _formatSectorTime(time),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (delta != null && _showComparison)
                      Text(
                        formatDelta(delta),
                        style: TextStyle(
                          color: delta < 0
                              ? const Color(0xFF00E676)
                              : const Color(0xFFFF5722),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsCard() {
    final m = _selectedAnalysis!.metrics;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'METRICS',
            style: TextStyle(
              color: Colors.grey,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          _MetricRow(
            label: 'Max Speed',
            value: '${m.maxSpeed} km/h',
            color: const Color(0xFF1E88E5),
          ),
          _MetricRow(
            label: 'Avg Speed',
            value: '${m.avgSpeed.toStringAsFixed(0)} km/h',
          ),
          _MetricRow(
            label: 'Full Throttle',
            value: '${m.fullThrottlePercent.toStringAsFixed(0)}%',
            color: const Color(0xFF00E676),
          ),
          _MetricRow(
            label: 'Braking',
            value: '${m.brakingPercent.toStringAsFixed(0)}%',
            color: const Color(0xFFFF5722),
          ),
          _MetricRow(
            label: 'Smoothness',
            value: '${m.steeringSmoothness.toStringAsFixed(0)}',
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }

  String _formatSectorTime(int ms) {
    if (ms <= 0) return '--.---';
    final secs = ms / 1000;
    return secs.toStringAsFixed(3);
  }
}

// =============================================================================
// LAP LIST TILE
// =============================================================================

class _LapListTile extends StatelessWidget {
  final StoredLap lap;
  final bool isSelected;
  final bool isReference;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _LapListTile({
    required this.lap,
    required this.isSelected,
    required this.isReference,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF1E88E5).withOpacity(0.2)
              : Colors.transparent,
          border: Border(
            left: BorderSide(
              color: isSelected
                  ? const Color(0xFF1E88E5)
                  : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Row(
          children: [
            // Lap number
            SizedBox(
              width: 30,
              child: Text(
                lap.lapNumber.toString(),
                style: TextStyle(
                  color: lap.isValid ? Colors.white : Colors.grey,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),

            // Lap time
            Expanded(
              child: Text(
                lap.formattedLapTime,
                style: TextStyle(
                  color: lap.isValid ? Colors.white : Colors.grey[600],
                  fontSize: 13,
                  fontFamily: 'monospace',
                  fontWeight: lap.isBest ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),

            // Indicators
            if (lap.isBest)
              const Icon(
                Icons.star,
                size: 14,
                color: Color(0xFF9C27B0),
              ),
            if (isReference && !lap.isBest)
              const Icon(
                Icons.flag,
                size: 14,
                color: Color(0xFF1E88E5),
              ),
            if (!lap.isValid)
              Icon(
                Icons.warning_amber,
                size: 14,
                color: Colors.grey[600],
              ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// METRIC ROW WIDGET
// =============================================================================

class _MetricRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _MetricRow({
    required this.label,
    required this.value,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.grey[500],
              fontSize: 11,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: color ?? Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// TRACE CHART - Speed/Throttle/Brake visualization
// =============================================================================

class TraceChart extends StatelessWidget {
  final List<TracePoint> primaryTrace;
  final List<TracePoint>? secondaryTrace;
  final double maxValue;
  final Color primaryColor;
  final Color secondaryColor;
  final bool showGrid;
  final int downsampleTo;
  final LapAnalyzer analyzer;

  const TraceChart({
    super.key,
    required this.primaryTrace,
    this.secondaryTrace,
    required this.maxValue,
    required this.primaryColor,
    this.secondaryColor = Colors.purple,
    this.showGrid = true,
    this.downsampleTo = 200,
    required this.analyzer,
  });

  @override
  Widget build(BuildContext context) {
    // Downsample for performance
    final primary = analyzer.downsampleTrace(primaryTrace, downsampleTo);
    final secondary = secondaryTrace != null
        ? analyzer.downsampleTrace(secondaryTrace!, downsampleTo)
        : null;

    return CustomPaint(
      painter: _TraceChartPainter(
        primaryTrace: primary,
        secondaryTrace: secondary,
        maxValue: maxValue,
        primaryColor: primaryColor,
        secondaryColor: secondaryColor,
        showGrid: showGrid,
      ),
      size: Size.infinite,
    );
  }
}

class _TraceChartPainter extends CustomPainter {
  final List<TracePoint> primaryTrace;
  final List<TracePoint>? secondaryTrace;
  final double maxValue;
  final Color primaryColor;
  final Color secondaryColor;
  final bool showGrid;

  _TraceChartPainter({
    required this.primaryTrace,
    this.secondaryTrace,
    required this.maxValue,
    required this.primaryColor,
    required this.secondaryColor,
    required this.showGrid,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (primaryTrace.isEmpty) return;

    final padding = const EdgeInsets.only(left: 40, right: 16, top: 8, bottom: 24);
    final chartRect = Rect.fromLTWH(
      padding.left,
      padding.top,
      size.width - padding.horizontal,
      size.height - padding.vertical,
    );

    // Draw grid
    if (showGrid) {
      _drawGrid(canvas, chartRect);
    }

    // Draw traces
    if (secondaryTrace != null && secondaryTrace!.isNotEmpty) {
      _drawTrace(canvas, chartRect, secondaryTrace!, secondaryColor.withOpacity(0.5));
    }
    _drawTrace(canvas, chartRect, primaryTrace, primaryColor);

    // Draw axes labels
    _drawAxesLabels(canvas, chartRect);
  }

  void _drawGrid(Canvas canvas, Rect rect) {
    final paint = Paint()
      ..color = const Color(0xFF2A2A2A)
      ..strokeWidth = 1;

    // Horizontal grid lines (5 lines)
    for (int i = 0; i <= 4; i++) {
      final y = rect.top + (rect.height * i / 4);
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), paint);
    }

    // Vertical grid lines (10 lines)
    for (int i = 0; i <= 10; i++) {
      final x = rect.left + (rect.width * i / 10);
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), paint);
    }
  }

  void _drawTrace(Canvas canvas, Rect rect, List<TracePoint> trace, Color color) {
    if (trace.isEmpty) return;

    final maxDistance = trace.last.distance;
    if (maxDistance <= 0) return;

    final path = Path();
    var first = true;

    for (final point in trace) {
      final x = rect.left + (point.distance / maxDistance) * rect.width;
      final y = rect.bottom - (point.value / maxValue) * rect.height;

      if (first) {
        path.moveTo(x, y.clamp(rect.top, rect.bottom));
        first = false;
      } else {
        path.lineTo(x, y.clamp(rect.top, rect.bottom));
      }
    }

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    canvas.drawPath(path, paint);
  }

  void _drawAxesLabels(Canvas canvas, Rect rect) {
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
    );

    // Y-axis labels
    for (int i = 0; i <= 4; i++) {
      final value = maxValue * (4 - i) / 4;
      textPainter.text = TextSpan(
        text: value.toInt().toString(),
        style: const TextStyle(color: Colors.grey, fontSize: 10),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(rect.left - textPainter.width - 4, rect.top + (rect.height * i / 4) - 5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TraceChartPainter oldDelegate) {
    return primaryTrace != oldDelegate.primaryTrace ||
        secondaryTrace != oldDelegate.secondaryTrace;
  }
}

// =============================================================================
// DUAL TRACE CHART - Throttle & Brake overlay
// =============================================================================

class DualTraceChart extends StatelessWidget {
  final List<TracePoint> throttleTrace;
  final List<TracePoint> brakeTrace;
  final LapAnalyzer analyzer;

  const DualTraceChart({
    super.key,
    required this.throttleTrace,
    required this.brakeTrace,
    required this.analyzer,
  });

  @override
  Widget build(BuildContext context) {
    final throttle = analyzer.downsampleTrace(throttleTrace, 200);
    final brake = analyzer.downsampleTrace(brakeTrace, 200);

    return CustomPaint(
      painter: _DualTracePainter(
        throttleTrace: throttle,
        brakeTrace: brake,
      ),
      size: Size.infinite,
    );
  }
}

class _DualTracePainter extends CustomPainter {
  final List<TracePoint> throttleTrace;
  final List<TracePoint> brakeTrace;

  _DualTracePainter({
    required this.throttleTrace,
    required this.brakeTrace,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final padding = const EdgeInsets.only(left: 40, right: 16, top: 8, bottom: 8);
    final chartRect = Rect.fromLTWH(
      padding.left,
      padding.top,
      size.width - padding.horizontal,
      size.height - padding.vertical,
    );

    // Filled areas
    _drawFilledTrace(canvas, chartRect, throttleTrace, const Color(0xFF00E676).withOpacity(0.3));
    _drawFilledTrace(canvas, chartRect, brakeTrace, const Color(0xFFFF5722).withOpacity(0.3));

    // Lines
    _drawTraceLine(canvas, chartRect, throttleTrace, const Color(0xFF00E676));
    _drawTraceLine(canvas, chartRect, brakeTrace, const Color(0xFFFF5722));
  }

  void _drawFilledTrace(Canvas canvas, Rect rect, List<TracePoint> trace, Color color) {
    if (trace.isEmpty) return;

    final maxDistance = trace.last.distance;
    if (maxDistance <= 0) return;

    final path = Path();
    path.moveTo(rect.left, rect.bottom);

    for (final point in trace) {
      final x = rect.left + (point.distance / maxDistance) * rect.width;
      final y = rect.bottom - (point.value.clamp(0, 1)) * rect.height;
      path.lineTo(x, y);
    }

    path.lineTo(rect.right, rect.bottom);
    path.close();

    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawTraceLine(Canvas canvas, Rect rect, List<TracePoint> trace, Color color) {
    if (trace.isEmpty) return;

    final maxDistance = trace.last.distance;
    if (maxDistance <= 0) return;

    final path = Path();
    var first = true;

    for (final point in trace) {
      final x = rect.left + (point.distance / maxDistance) * rect.width;
      final y = rect.bottom - (point.value.clamp(0, 1)) * rect.height;

      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _DualTracePainter oldDelegate) => true;
}

// =============================================================================
// DELTA CHART - Time delta visualization
// =============================================================================

class DeltaChart extends StatelessWidget {
  final List<TracePoint> deltaTrace;
  final LapAnalyzer analyzer;

  const DeltaChart({
    super.key,
    required this.deltaTrace,
    required this.analyzer,
  });

  @override
  Widget build(BuildContext context) {
    final trace = analyzer.downsampleTrace(deltaTrace, 200);

    return CustomPaint(
      painter: _DeltaChartPainter(deltaTrace: trace),
      size: Size.infinite,
    );
  }
}

class _DeltaChartPainter extends CustomPainter {
  final List<TracePoint> deltaTrace;

  _DeltaChartPainter({required this.deltaTrace});

  @override
  void paint(Canvas canvas, Size size) {
    if (deltaTrace.isEmpty) return;

    final padding = const EdgeInsets.only(left: 40, right: 16, top: 8, bottom: 8);
    final chartRect = Rect.fromLTWH(
      padding.left,
      padding.top,
      size.width - padding.horizontal,
      size.height - padding.vertical,
    );

    // Find max absolute delta for scaling
    double maxDelta = 0;
    for (final p in deltaTrace) {
      if (p.value.abs() > maxDelta) maxDelta = p.value.abs();
    }
    maxDelta = maxDelta.clamp(0.1, 5.0); // Clamp to reasonable range

    // Zero line
    final zeroY = chartRect.top + chartRect.height / 2;
    canvas.drawLine(
      Offset(chartRect.left, zeroY),
      Offset(chartRect.right, zeroY),
      Paint()..color = Colors.grey[700]!,
    );

    // Delta line
    final maxDistance = deltaTrace.last.distance;
    if (maxDistance <= 0) return;

    final path = Path();
    var first = true;

    for (final point in deltaTrace) {
      final x = chartRect.left + (point.distance / maxDistance) * chartRect.width;
      final normalizedDelta = (point.value / maxDelta).clamp(-1.0, 1.0);
      final y = zeroY - normalizedDelta * (chartRect.height / 2);

      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }

    // Color based on final delta
    final finalDelta = deltaTrace.last.value;
    final color = finalDelta < 0
        ? const Color(0xFF00E676) // Faster (green)
        : const Color(0xFFFF5722); // Slower (red)

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _DeltaChartPainter oldDelegate) => true;
}
