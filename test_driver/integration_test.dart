import 'package:integration_test/integration_test_driver.dart';

// Lets the integration tests run on optimised builds:
// flutter drive --profile --driver=test_driver/integration_test.dart --target=integration_test/export_test.dart
Future<void> main() => integrationDriver();
