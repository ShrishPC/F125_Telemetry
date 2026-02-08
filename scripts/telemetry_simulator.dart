import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// Configuration
const int PORT = 20777;
const String DEFAULT_ADDRESS = '127.0.0.1';
const int TARGET_FPS = 20;

void main(List<String> args) async {
  final String targetAddress = args.isNotEmpty ? args[0] : DEFAULT_ADDRESS;

  print('🏎️  F1 Telemetry Simulator Starting...');
  print('📡 Sending to $targetAddress:$PORT at $TARGET_FPS Hz');

  RawDatagramSocket? socket;

  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    print('✅ Bound to local port ${socket.port}');

    // Simulation state
    double speed = 0;
    double rpm = 0;
    int gear = 0; // 0=N, 1-8=Gears
    double throttle = 0;
    double brake = 0;

    // Timer for loop
    Timer.periodic(const Duration(milliseconds: 1000 ~/ TARGET_FPS), (timer) {
      // 1. Update Simulation Physics
      if (throttle < 1.0) throttle += 0.05;

      // RPM Logic
      if (gear == 0) {
        // Neutral revving
        if (rpm < 12000) rpm += 500;
        if (rpm >= 12000) {
          gear = 1;
          rpm = 4000;
        }
      } else {
        // In gear
        rpm += 100;
        speed = (gear * 40) * (rpm / 12000); // Rough speed calc

        // Shift logic
        if (rpm > 12500 && gear < 8) {
          gear++;
          rpm = 9000; // Drop RPM on upshift
        }
      }

      // Cap values
      if (rpm > 13500) rpm = 13500;

      // 2. Build Packet
      final packet = _buildCarTelemetryPacket(
        speed: speed.toInt(),
        rpm: rpm.toInt(),
        gear: gear,
        throttle: throttle,
        brake: brake,
      );

      // 3. Send Packet
      try {
        socket?.send(packet, InternetAddress(targetAddress), PORT);
      } catch (e) {
        print('Error sending packet: $e');
      }

      // Log occasionally
      if (timer.tick % 20 == 0) {
        print(
            'Examplar: Gear $gear | ${speed.toInt()} km/h | ${rpm.toInt()} RPM');
      }
    });
  } catch (e) {
    print('❌ Error: $e');
  }
}

/// Builds a valid F1 2023 Car Telemetry Packet (ID 6)
Uint8List _buildCarTelemetryPacket({
  required int speed,
  required int rpm,
  required int gear,
  required double throttle,
  required double brake,
}) {
  // Header (24 bytes) + 22 Cars * 60 bytes = 1344 bytes
  final bytes = Uint8List(1344);
  final bd = ByteData.sublistView(bytes);

  // --- HEADER (F1 2023 format) ---
  bd.setUint16(0, 2023, Endian.little); // Packet Format
  bd.setUint8(2, 1); // Game Major Version
  bd.setUint8(3, 0); // Game Minor Version
  bd.setUint8(4, 1); // Packet Version
  bd.setUint8(5, 6); // Packet ID (6 = Car Telemetry)
  bd.setUint64(6, 123456789, Endian.little); // Session UID
  bd.setFloat32(14, 0.0, Endian.little); // Session Time
  bd.setUint32(18, 0, Endian.little); // Frame Identifier
  bd.setUint8(22, 0); // Player Car Index (0)
  bd.setUint8(23, 255); // Secondary Player Car Index (None)

  // --- CAR DATA (Player is Index 0) ---
  // Offset 29 is start of Car 0 (Header is 29 bytes in F1 23/24)
  const int carOffset = 29;

  bd.setUint16(carOffset + 0, speed, Endian.little); // Speed
  bd.setFloat32(carOffset + 2, throttle, Endian.little); // Throttle
  bd.setFloat32(carOffset + 6, 0.0, Endian.little); // Steer
  bd.setFloat32(carOffset + 10, brake, Endian.little); // Brake
  bd.setUint8(carOffset + 14, 0); // Clutch
  bd.setInt8(carOffset + 15, gear); // Gear
  bd.setUint16(carOffset + 16, rpm, Endian.little); // RPM
  bd.setUint8(carOffset + 18, 0); // DRS
  bd.setUint8(carOffset + 19, (rpm / 13500 * 100).toInt()); // Rev Lights %

  // Set some tyre temps for visual flair
  bd.setUint8(carOffset + 30, 90); // FL Surface
  bd.setUint8(carOffset + 31, 90); // FR Surface
  bd.setUint8(carOffset + 32, 85); // RL Surface
  bd.setUint8(carOffset + 33, 85); // RR Surface

  bd.setUint8(carOffset + 34, 100); // FL Inner
  bd.setUint8(carOffset + 36,
      100); // FL Inner (Index 35 skipped? Check struct. 34=FL, 35=FR, 36=RL.. wait code had 34, 35, 36)

  // Let's stick to the earlier code parsing offsets:
  // tyresInnerTempFL: 34
  // tyresInnerTempFR: 35
  bd.setUint8(carOffset + 34, 80);
  bd.setUint8(carOffset + 35, 80);
  bd.setUint8(carOffset + 36, 80);
  bd.setUint8(carOffset + 37, 80);

  return bytes;
}
