/// Parses a `Retry-After` header value the way the session engine does
/// (`core/session-engine/src/retry_after.cpp`); both read
/// `conformance/retry_after_vectors.json`.
library;

/// Longest header value, after trimming, that is parsed at all.
const maxRetryAfterHeaderLength = 128;

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

bool _isAsciiSpace(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0d);

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

String _asciiTrim(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _isAsciiSpace(text.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isAsciiSpace(text.codeUnitAt(end - 1))) {
    end--;
  }
  return text.substring(start, end);
}

Duration _capped(int delayMs, Duration cap) {
  if (delayMs <= 0) return Duration.zero;
  final capMs = cap.inMilliseconds;
  return Duration(milliseconds: delayMs > capMs ? capMs : delayMs);
}

/// Delay a `Retry-After` [raw] value asks for, capped at [cap], or null when
/// the value is not delta-seconds or an IMF-fixdate. [nowWall] is the wall
/// clock a date is read against (a date is the only value that needs it).
Duration? parseRetryAfter(
  String raw, {
  required DateTime nowWall,
  required Duration cap,
}) {
  final value = _asciiTrim(raw);
  if (value.isEmpty || value.length > maxRetryAfterHeaderLength) return null;
  if (value.codeUnits.every(_isDigit)) {
    final capSeconds = cap.inMilliseconds ~/ 1000;
    var seconds = 0;
    for (final c in value.codeUnits) {
      seconds = seconds * 10 + (c - 0x30);
      if (seconds > capSeconds) return cap;
    }
    return _capped(seconds * 1000, cap);
  }
  final epochMs = _parseImfFixdateMs(value);
  if (epochMs == null) return null;
  return _capped(epochMs - nowWall.toUtc().millisecondsSinceEpoch, cap);
}

bool _validDay(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) return false;
  const days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  var max = days[month - 1];
  if (month == 2) {
    final leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    max = leap ? 29 : 28;
  }
  return day <= max;
}

/// `Sun, 06 Nov 1994 08:49:37 GMT`, exactly (29 characters).
int? _parseImfFixdateMs(String v) {
  if (v.length != 29) return null;
  if (!_weekdays.contains(v.substring(0, 3)) ||
      v[3] != ',' ||
      v[4] != ' ' ||
      v[7] != ' ' ||
      v[11] != ' ' ||
      v[16] != ' ' ||
      v[19] != ':' ||
      v[22] != ':' ||
      v[25] != ' ' ||
      v.substring(26) != 'GMT') {
    return null;
  }
  for (final i in const [5, 6, 12, 13, 14, 15, 17, 18, 20, 21, 23, 24]) {
    if (!_isDigit(v.codeUnitAt(i))) return null;
  }
  int num(int from, int to) => int.parse(v.substring(from, to));
  final day = num(5, 7);
  final month = _months.indexOf(v.substring(8, 11)) + 1;
  final year = num(12, 16);
  final hour = num(17, 19);
  final minute = num(20, 22);
  var second = num(23, 25);
  if (month == 0 ||
      !_validDay(year, month, day) ||
      hour > 23 ||
      minute > 59 ||
      second > 60) {
    return null;
  }
  if (second == 60) second = 59;
  return DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
  ).millisecondsSinceEpoch;
}
