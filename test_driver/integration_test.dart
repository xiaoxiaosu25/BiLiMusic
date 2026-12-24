import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';
import 'package:path/path.dart' as p;

Future<void> main() async {
  final screenshotsDir =
      Platform.environment['BILIMUSIC_ANDROID_SCREENSHOTS_DIR'];
  final reportPath = Platform.environment['BILIMUSIC_ANDROID_REPORT_PATH'];
  await integrationDriver(
    onScreenshot: (name, image, [args]) async {
      if (screenshotsDir != null && screenshotsDir.isNotEmpty) {
        final dir = Directory(screenshotsDir);
        await dir.create(recursive: true);
        final file = File(p.join(dir.path, '$name.png'));
        await file.writeAsBytes(image, flush: true);
      }
      return true;
    },
    writeResponseOnFailure: true,
    responseDataCallback: (data) async {
      if (reportPath != null && reportPath.isNotEmpty) {
        final file = File(reportPath);
        await file.parent.create(recursive: true);
        final sanitized = data == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(data)
          ..remove('screenshots');
        await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert(sanitized),
          flush: true,
        );
      }
    },
  );
}
