import '../calendar_sources/ics_zone_support.dart';

/// An explicit clock used for typed Calendar entries. The wall values carry
/// civil fields in a UTC DateTime, independent of the device's offset.
final class CalendarEntryZone {
  const CalendarEntryZone._(this.id, this._zone);

  final String id;
  final IcsZone _zone;

  DateTime wallAt(DateTime instant) => _zone.wallAt(instant);

  List<DateTime> instantsAt(DateTime wall) {
    final matches = <DateTime>[];
    for (final offset in _zone.offsets) {
      final candidate = wall.subtract(Duration(seconds: offset));
      if (_zone.offsetAt(candidate) == offset) matches.add(candidate);
    }
    return matches..sort();
  }
}

CalendarEntryZone? calendarEntryZoneForId(String id) {
  final zone = ianaCalendarZone(id);
  return zone == null ? null : CalendarEntryZone._(id, zone);
}

String calendarWeekdayLabel(int weekday) => const [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
][weekday - DateTime.monday];

/// Strips only explicit timing modifiers. Ordinary `@Studio` locations and
/// quoted text still go through Easy's regular event parser.
({
  String text,
  int? weekday,
  CalendarEntryZone? zone,
  String? postfixSchedule,
  String? error,
})
readCalendarEntryTiming(String input) {
  var text = input.trim();
  CalendarEntryZone? zone;
  final tokens = _explicitZones(text).toList();
  if (tokens.length > 1) {
    return (
      text: text,
      weekday: null,
      zone: null,
      postfixSchedule: null,
      error: _oneZone,
    );
  }
  if (tokens.singleOrNull case final token?) {
    final name = _zoneName(token);
    final upper = name.toUpperCase();
    final canonical = upper == 'UTC' || upper == 'GMT' ? 'UTC' : name;
    zone = canonical == 'UTC' || canonical.contains('/')
        ? calendarEntryZoneForId(canonical)
        : null;
    if (zone == null) {
      return (
        text: text,
        weekday: null,
        zone: null,
        postfixSchedule: null,
        error: _invalidZone,
      );
    }
    text = '${text.substring(0, token.start)}${text.substring(token.end)}'
        .trim();
  }

  final repeat =
      _weeklyPrefix.firstMatch(text) ??
      _unquotedMatches(_weeklyPostfix, text).firstOrNull;
  if (repeat == null) {
    return (
      text: text,
      weekday: null,
      zone: zone,
      postfixSchedule: null,
      error: calendarEntryUsesRepeat(text) ? _invalidRepeat : null,
    );
  }
  final title = text.substring(0, repeat.start).trimRight();
  final following = text.substring(repeat.end);
  if (_additionalWeekday.hasMatch(following) ||
      calendarEntryUsesRepeat(title) ||
      calendarEntryUsesRepeat(following)) {
    return (
      text: text,
      weekday: null,
      zone: zone,
      postfixSchedule: null,
      error: _invalidRepeat,
    );
  }
  final schedule = following.replaceFirst(_repeatPunctuation, '');
  return (
    text: title.isEmpty ? schedule : '$title $schedule'.trimRight(),
    weekday: _weekdayNumber(repeat[1]!),
    zone: zone,
    postfixSchedule: title.isEmpty ? null : schedule,
    error: null,
  );
}

/// The general review surface must never reduce an explicit repeat to a
/// one-time event.
bool calendarEntryUsesRepeat(String text) =>
    _repeatPrefix.hasMatch(text.trimLeft()) ||
    _containsUnquotedRepeat(_repeatAnywhere, text) ||
    _containsUnquotedRepeat(_uncertainWeeklyModifier, text);

bool calendarEntryUsesNamedZone(String text) => _explicitZones(text).isNotEmpty;

bool taskEntryUsesRepeat(String text) =>
    _containsUnquotedRepeat(_repeatAnywhere, text) ||
    _containsUnquotedRepeat(_taskRepeatVariants, text);

bool _containsUnquotedRepeat(RegExp pattern, String text) =>
    _unquotedMatches(pattern, text).isNotEmpty;

Iterable<RegExpMatch> _unquotedMatches(RegExp pattern, String text) sync* {
  final matches = pattern.allMatches(text).iterator;
  if (!matches.moveNext()) return;
  final quotes = _quotes.allMatches(text).iterator;
  var hasQuote = quotes.moveNext();
  do {
    final match = matches.current;
    while (hasQuote && quotes.current.end <= match.start) {
      hasQuote = quotes.moveNext();
    }
    if (!hasQuote || match.start < quotes.current.start) yield match;
  } while (matches.moveNext());
}

/// A single weekly task date can follow the title or lead it. A null weekday
/// retains an explicit cadence that needs the Repeat editor.
({String text, int? weekday})? readTaskEntryRepeat(String text) {
  if (!taskEntryUsesRepeat(text)) return null;
  if (calendarEntryUsesNamedZone(text)) return (text: text, weekday: null);
  if (_weeklyPrefix.firstMatch(text) case final prefix?) {
    final rest = text.substring(prefix.end);
    if (!_additionalWeekday.hasMatch(rest) && !taskEntryUsesRepeat(rest)) {
      final title = rest.replaceFirst(_repeatPunctuation, '').trim();
      if (title.isNotEmpty) {
        return (text: title, weekday: _weekdayNumber(prefix[1]!));
      }
    }
  }
  if (_weeklyTaskSuffix.firstMatch(text) case final suffix?) {
    final title = text.substring(0, suffix.start).trim();
    if (title.isNotEmpty &&
        !_quoted(text, suffix.start) &&
        !taskEntryUsesRepeat(title)) {
      return (text: title, weekday: _weekdayNumber(suffix[1]!));
    }
  }
  return (text: text, weekday: null);
}

int _weekdayNumber(String name) =>
    _weekdays.indexOf(name.toLowerCase().substring(0, 3)) + 1;

Iterable<RegExpMatch> _explicitZones(String text) => _unquotedMatches(
  _zoneToken,
  text,
).where((match) => _zoneShape.hasMatch(_zoneName(match)));

/// Device-clock matches for a civil minute, including both sides of a fold.
/// The local DateTime constructor by itself can silently normalize the input.
List<DateTime> deviceCalendarInstantsAt(DateTime wall) {
  final offsets = {
    for (final day in [-2, 0, 2])
      wall.add(Duration(days: day)).toLocal().timeZoneOffset,
  };
  final matches = <DateTime>[];
  for (final offset in offsets) {
    final candidate = wall.subtract(offset).toLocal();
    if (candidate.timeZoneOffset == offset) matches.add(candidate);
  }
  return matches..sort();
}

/// Finds the first civil weekday that can still occur at the requested time.
/// A future gap or fold stays on that date for explicit validation.
DateTime firstCalendarWeekday({
  required int weekday,
  required DateTime now,
  required int? minute,
  CalendarEntryZone? zone,
}) {
  final current = zone?.wallAt(now) ?? _deviceWallAt(now);
  final today = DateTime.utc(current.year, current.month, current.day);
  final distance = (weekday - today.weekday) % DateTime.daysPerWeek;
  if (distance != 0 || minute == null) {
    return today.add(Duration(days: distance));
  }
  final wall = today.add(Duration(minutes: minute));
  final instants = zone == null
      ? deviceCalendarInstantsAt(wall)
      : zone.instantsAt(wall);
  final alreadyPassed = instants.isEmpty
      ? wall.isBefore(current)
      : instants.last.isBefore(now);
  return alreadyPassed
      ? today.add(const Duration(days: DateTime.daysPerWeek))
      : today;
}

DateTime _deviceWallAt(DateTime instant) {
  final local = instant.toLocal();
  return local.toUtc().add(local.timeZoneOffset);
}

const _oneZone = 'Enter one time zone for this event.';
const _invalidZone = 'Use a time zone such as @UTC or @Europe/London.';
const _invalidRepeat = 'Use “every” and one weekday, such as “every Tuesday”.';
const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const _weekday =
    r'mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?';
final _repeatPrefix = RegExp(r'^every\b', caseSensitive: false);
const _singleWeeklyCadence = 'every[ \\t]+($_weekday)\\.?(?=\\s|[,/:&]|\$)';
final _weeklyPrefix = RegExp('^$_singleWeeklyCadence', caseSensitive: false);
final _weeklyPostfix = RegExp(
  '(?<=\\s)(?:on[ \\t]+)?$_singleWeeklyCadence',
  caseSensitive: false,
);
final _weeklyTaskSuffix = RegExp(
  '\\s+(?:on[ \\t]+)?every[ \\t]+($_weekday)[.!?]?\$',
  caseSensitive: false,
);
final _repeatAnywhere = RegExp(
  '(?<!\\w)every[ \\t]+(?:(?:other|second|third|\\d+)[ \\t]+)?'
  '(?:$_weekday|weekdays?|weekends?|days?|weeks?|months?|years?|'
  'mornings?|afternoons?|evenings?)\\b',
  caseSensitive: false,
);
final _uncertainWeeklyModifier = RegExp(
  '(?<!\\w)every[ \\t]+[\\p{L}\\d-]+[ \\t]+(?:$_weekday)'
  '(?=[.,]?[ \\t]+(?:at\\b|from\\b|noon\\b|midnight\\b|all[ -]+day\\b|\\d))',
  caseSensitive: false,
  unicode: true,
);
final _taskRepeatVariants = RegExp(
  '(?<!\\w)(?:each|every[ \\t]+(?:single|alternate|first|fourth|fifth))[ \\t]+'
  '(?:$_weekday|weekdays?|weekends?|days?|weeks?|months?|years?)\\b',
  caseSensitive: false,
);
final _additionalWeekday = RegExp(
  '^[ \\t]*(?:[,/&]|and\\b|or\\b)[ \\t]*(?:$_weekday)\\b',
  caseSensitive: false,
);
final _repeatPunctuation = RegExp(r'^[\s,:]+');
final _zoneToken = RegExp(r'(?<!\S)@(\S+)');
final _zoneShape = RegExp(
  r'^(?:[a-z][a-z0-9_+-]*(?:/[a-z][a-z0-9_+-]*)+|(?:UTC|GMT)(?:[+-].*)?|'
  r'BST|CET|CEST|EET|EEST|EST|EDT|CST|CDT|MST|MDT|PST|PDT|AKST|AKDT|HST|IST|JST|KST|'
  r'AEST|AEDT|ACST|ACDT|AWST|NZST|NZDT)$',
  caseSensitive: false,
);
final _zonePunctuation = RegExp(r'[,.;!?]+$');
final _quotes = RegExp(r'"[^"]*"|“[^”]*”');

String _zoneName(RegExpMatch match) =>
    match[1]!.replaceFirst(_zonePunctuation, '');

bool _quoted(String text, int index) => _quotes
    .allMatches(text)
    .any((quote) => quote.start <= index && index < quote.end);
