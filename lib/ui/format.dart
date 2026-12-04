// Shared formatting helpers for the UI layer.
//
// Small, pure functions used by several widgets: durations and counts
// must read the same everywhere.

/// Seconds in an hour, for the `h:mm:ss` split.
const _secondsPerHour = 3600;

/// Counts from here up are rendered in millions instead of thousands.
const _countPerMillion = 1000000;

/// Formats a millisecond count as `m:ss`.
String formatClock(int milliseconds) {
  if (milliseconds <= 0) return '0:00';
  final seconds = milliseconds ~/ 1000;

  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Formats [seconds] as `m:ss`, or `h:mm:ss` for long tracks.
/// Negative or unknown durations render as `0:00`.
String formatDuration(int seconds) {
  if (seconds <= 0) return '0:00';
  final hours = seconds ~/ _secondsPerHour;
  final minutes = (seconds % _secondsPerHour) ~/ 60;
  final secs = seconds % 60;
  final ss = secs.toString().padLeft(2, '0');
  if (hours == 0) return '$minutes:$ss';
  final mm = minutes.toString().padLeft(2, '0');

  return '$hours:$mm:$ss';
}

/// Compact K/M rendering of [count]; negative counts render as empty.
/// Shared by the likes and plays rows so both read the same.
String compactCount(int count) {
  if (count < 0) return '';
  if (count < 1000) return '$count';
  if (count < _countPerMillion) {
    final thousands = count / 1000;

    return thousands >= 100
        ? '${thousands.round()}K'
        : '${thousands.toStringAsFixed(1)}K';
  }
  final millions = count / _countPerMillion;

  return millions >= 100
      ? '${millions.round()}M'
      : '${millions.toStringAsFixed(1)}M';
}

/// Months in a year, the top of the 1-based month range a date string
/// carries.
const _monthsPerYear = 12;

/// Full month names, indexed from zero for a date's 1-based month number.
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Formats a release date as the catalogue writes it — `YYYY`, `YYYY-MM` or
/// `YYYY-MM-DD` — as `12 August 2012`, or `August 2012` when there is no
/// day. Anything unexpected is left as it came.
String formatReleaseDate(String date) {
  final parts = date.split('-');
  if (parts.length == 3) {
    final day = int.tryParse(parts[2]);
    final month = int.tryParse(parts[1]);
    if (day != null && month != null && month >= 1 && month <= _monthsPerYear) {
      return '$day ${_months[month - 1]} ${parts[0]}';
    }

    return date;
  }
  if (parts.length == 2) {
    final month = int.tryParse(parts[1]);
    if (month != null && month >= 1 && month <= _monthsPerYear) {
      return '${_months[month - 1]} ${parts[0]}';
    }
  }

  return date;
}
