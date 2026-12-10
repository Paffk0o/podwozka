// Runs the registration E2E scenario headless on the host VM — no emulator needed:
//   flutter test tool/e2e_registration_host_test.dart
// Not picked up by a plain `flutter test`, so CI keeps running only test/.
import '../integration_test/registration_flow_test.dart' as e2e;

void main() => e2e.main();
