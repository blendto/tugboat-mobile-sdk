// Runs the per-URL error-body fixtures in `conformance/evidence/network_call/`
// (BLE-623) against the real Dart `ErrorBodyUrlPolicy`. The C++ engine runs
// the same files, so native adapters and Flutter keep one set of rules.
//
// The fixture input carries the rules (`errorBodyDenyUrls`, `errorBodyUrls`)
// and the host and the raw percent-encoded path of the request URL and of
// each redirect hop (`requestUrls`), as a native host sends them; the engine
// normalises the path, and here the URL is parsed from them as Dart does. The
// expected `data` keeps the error body exactly when the policy permits every
// URL.
//
// `conformance/url_path_vectors.json` pins how a raw URL reads (host and
// normalised path); the C++ engine, OkHttp and Swift run it too.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat_dio/src/error_body_url_policy.dart';

const _ruleKeys = ['errorBodyDenyUrls', 'errorBodyUrls', 'requestUrls'];

bool _retained(Map<String, Object?> input) {
  final deny =
      (input['errorBodyDenyUrls'] as List<Object?>?)?.cast<String>() ??
      const <String>[];
  final allow = (input['errorBodyUrls'] as List<Object?>?)?.cast<String>();
  final policy = ErrorBodyUrlPolicy.lenient(deny: deny, allow: allow);
  if (policy.isUnrestricted) return true;
  final urls = (input['requestUrls'] as List<Object?>? ?? const [])
      .cast<Map<String, Object?>>()
      .map((url) => Uri.parse('https://${url['host']}${url['path']}'))
      .toList();
  // No URL: the host could not read one, so a restricted policy fails closed.
  if (urls.isEmpty) return false;
  final request = urls.first;
  return policy.permits(
    '${request.scheme}://${request.host}',
    request.path,
    redirects: urls.skip(1).toList(),
  );
}

void main() {
  final directory = Directory('../../../../conformance/evidence/network_call');
  final fixtures = directory
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('.json'))
      .map(
        (file) => (
          file.uri.pathSegments.last,
          jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
        ),
      )
      .where(
        (fixture) => (fixture.$2['input']! as Map<String, Object?>).keys.any(
          _ruleKeys.contains,
        ),
      )
      .toList();

  test('finds the per-URL error-body fixtures', () {
    expect(fixtures.length, greaterThanOrEqualTo(20));
  });

  for (final (file, fixture) in fixtures) {
    test(file, () {
      final input = fixture['input']! as Map<String, Object?>;
      final data =
          (fixture['expected']! as Map<String, Object?>)['data']!
              as Map<String, Object?>;
      expect(
        _retained(input),
        data.containsKey('errorResponseBody'),
        reason: fixture['description'] as String?,
      );
    });
  }

  group('url_path_vectors.json', () {
    final vectors =
        ((jsonDecode(
                      File(
                        '../../../../conformance/url_path_vectors.json',
                      ).readAsStringSync(),
                    )
                    as Map<String, Object?>)['vectors']!
                as List<Object?>)
            .cast<Map<String, Object?>>();

    test('has the vectors', () {
      expect(vectors.length, greaterThanOrEqualTo(15));
    });

    for (final vector in vectors) {
      test(vector['name']! as String, () {
        final subject = hostAndPathOf(Uri.parse(vector['url']! as String));
        expect(
          subject.host,
          (vector['dartHost'] ?? vector['host']) as String,
          reason: 'host',
        );
        expect(subject.path, vector['path'], reason: 'path');
      });
    }
  });
}
