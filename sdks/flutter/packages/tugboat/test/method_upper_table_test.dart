// The session engine upper-cases a network_call method with a table generated
// from Dart's `String.toUpperCase` (tool/dev/gen_method_upper_table.dart).
// This fails when the committed table no longer matches what the generator
// gives on this Dart SDK; run the generator and commit the result.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../../../tool/dev/gen_method_upper_table.dart';
import 'helpers/conformance_fixture.dart';

void main() {
  test('core/session-engine/src/method_upper_table.h is up to date', () {
    final root = findConformanceRoot().parent;
    final file = File('${root.path}/$methodUpperTableHeader');
    expect(
      file.readAsStringSync() == generateMethodUpperTable(),
      isTrue,
      reason:
          '$methodUpperTableHeader is out of date: run '
          '`dart run tool/dev/gen_method_upper_table.dart`.',
    );
  });
}
