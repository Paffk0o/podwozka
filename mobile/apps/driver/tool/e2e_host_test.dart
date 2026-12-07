// Runs the E2E scenarios headless on the host VM — no emulator needed:
//   flutter test tool/e2e_host_test.dart
// (`flutter test integration_test/...` itself always asks for a device.) Not picked up by a plain
// `flutter test`, so CI keeps running only test/.
import '../integration_test/ride_flow_test.dart' as e2e;

void main() => e2e.main();
