import 'capture/calendar_entry_timing.dart';

class EventCaptureText {
  const EventCaptureText({
    required this.title,
    required this.date,
    this.start,
    this.end,
    this.duration,
    this.allDay = false,
    this.location,
    this.repeatWeekday,
    this.zone,
    this.hasExplicitDate = false,
    this.error,
  });

  final String title;
  final DateTime date;
  final DateTime? start;
  final DateTime? end;
  final Duration? duration;
  final bool allDay;
  final String? location;
  final int? repeatWeekday;
  final CalendarEntryZone? zone;
  final bool hasExplicitDate;
  final String? error;
}

class TaskCaptureText {
  const TaskCaptureText({
    required this.title,
    this.dueDate,
    this.dueAt,
    this.hasExplicitDeadline = false,
    this.error,
  });

  final String title;
  final DateTime? dueDate;
  final DateTime? dueAt;
  final bool hasExplicitDeadline;
  final String? error;
}

typedef CaptureCategoryTarget = ({
  String text,
  String? category,
  bool ambiguous,
});

final _categorySlash = RegExp(r'(?<!\S)/(?!/)');
final _categoryPathSpacing = RegExp(r'\s*/\s*');
final _categorySpacing = RegExp(r'\s+');

String _categoryKey(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll(_categoryPathSpacing, '/')
    .replaceAll(_categorySpacing, ' ');

/// Only a known category at the end of the input is treated as a destination.
/// Earlier slashes, quoted text and unknown names remain part of the entry.
CaptureCategoryTarget parseCaptureCategoryTarget(
  String text,
  Map<String, String> labels, {
  Map<String, String> paths = const {},
}) {
  if (labels.isEmpty || !_categorySlash.hasMatch(text)) {
    return (text: text, category: null, ambiguous: false);
  }
  final ids = <String, List<String>>{};
  final names = <String, List<String>>{};
  var maxSlashes = 0;
  void addKey(Map<String, List<String>> lookup, String key, String id) {
    (lookup[key] ??= []).add(id);
    final slashes = '/'.allMatches(key).length;
    if (slashes > maxSlashes) maxSlashes = slashes;
  }

  for (final entry in labels.entries) {
    addKey(ids, _categoryKey(entry.key), entry.key);
    for (final key in {
      _categoryKey(entry.value),
      if (paths[entry.key] case final path?) _categoryKey(path),
    }) {
      addKey(names, key, entry.key);
    }
  }

  // A normalized category retains every slash. Only the final path-sized
  // suffix can match a catalog entry.
  var tailStart = text.length;
  for (
    var remaining = maxSlashes;
    remaining >= 0 && tailStart > 0;
    remaining--
  ) {
    final slash = text.lastIndexOf('/', tailStart - 1);
    tailStart = slash < 0 ? 0 : slash;
  }
  for (final marker in _categorySlash.allMatches(text, tailStart)) {
    if (_quoted(text, marker)) continue;
    final key = _categoryKey(text.substring(marker.end));
    if (key.isEmpty) continue;
    final matches = ids[key] ?? names[key];
    if (matches != null) {
      return (
        text: text.substring(0, marker.start).trimRight(),
        category: matches.singleOrNull,
        ambiguous: matches.length > 1,
      );
    }
  }
  return (text: text, category: null, ambiguous: false);
}

/// Reads explicitly supplied scheduling details and preserves missing times.
/// Relative phrases use [now] when provided. [date] anchors an undated entry.
EventCaptureText parseEventCapture(
  String input, {
  required DateTime date,
  DateTime? now,
}) => _parseEventCapture(input, date: date, now: now);

/// Typed Calendar capture can explicitly select a weekly schedule or clock.
/// Other capture paths keep their existing single-event contract.
EventCaptureText parseTypedCalendarEvent(
  String input, {
  required DateTime date,
  required DateTime now,
}) {
  final modifiers = readCalendarEntryTiming(input);
  if (modifiers.error case final error?) {
    return EventCaptureText(
      title: input.trim(),
      date: _day(date),
      error: error,
    );
  }
  if (modifiers.postfixSchedule case final schedule?
      when !_hasExplicitPostfixTiming(schedule)) {
    return EventCaptureText(
      title: input.trim(),
      date: _day(date),
      error: 'Enter an exact start time or “all day” after the weekday.',
    );
  }
  return _parseEventCapture(
    modifiers.text,
    date: date,
    now: now,
    repeatWeekday: modifiers.weekday,
    zone: modifiers.zone,
  );
}

bool _hasExplicitPostfixTiming(String schedule) {
  if (_allDay.matchAsPrefix(schedule) != null) return true;
  if (_range.matchAsPrefix(schedule) case final range?) {
    return _qualifiedRange(range) && !_needsRangePeriod(range[2]!, range[3]!);
  }
  if (_singleTime.matchAsPrefix(schedule) case final time?) {
    final token = time[2]!;
    return _strongClock(token) ||
        _namedClock(token) ||
        _parseClock(token)?.inferPeriod == false;
  }
  return false;
}

EventCaptureText _parseEventCapture(
  String input, {
  required DateTime date,
  required DateTime? now,
  int? repeatWeekday,
  CalendarEntryZone? zone,
}) {
  final clockNow = zone == null
      ? now?.toLocal() ?? date
      : zone.wallAt(now ?? date);
  final reference = _day(clockNow, utc: zone != null);
  final place = _takeLocation(input.trim());
  final duration = _takeDuration(place.text);
  final clocks = _takeClocks(duration.text, reference);
  final allDay = _takeAllDay(
    clocks.text,
    reference,
    allowLeading: repeatWeekday != null,
  );
  final vagueDayPart = _vagueDayPartSuffix.firstMatch(allDay.text);
  final dayPart = vagueDayPart != null && !_quoted(allDay.text, vagueDayPart)
      ? vagueDayPart
      : null;
  final dateText = dayPart == null
      ? allDay.text
      : _remove(allDay.text, dayPart.end - dayPart[1]!.length, dayPart.end);
  final datePhrase = _takeDate(
    dateText,
    reference,
    allowLeading:
        allDay.value || clocks.start != null || duration.value != null,
  );
  final startClock = clocks.start;
  final endClock = clocks.end;
  final (startMinute, endMinute) = startClock == null
      ? (null, null)
      : _resolveRange(startClock, endClock);
  final repeatedDate = repeatWeekday == null
      ? null
      : firstCalendarWeekday(
          weekday: repeatWeekday,
          now: now ?? date,
          minute: startMinute,
          zone: zone,
        );
  final firstRepeat = repeatedDate == null
      ? null
      : _validatedDay(
          repeatedDate.year,
          repeatedDate.month,
          repeatedDate.day,
          utc: zone != null,
        );
  final effectiveDate =
      firstRepeat ?? datePhrase.value ?? _day(date, utc: zone != null);
  var error = _isUnresolvedZone(place.text)
      ? 'Enter the time in your device’s time zone.'
      : duration.error ?? clocks.error ?? datePhrase.error;
  if (error == null &&
      _hasUnresolvedEventDate(
        datePhrase.text,
        hasSchedulingCue:
            clocks.start != null || duration.value != null || allDay.value,
      )) {
    error = _invalidDate;
  }
  if (repeatWeekday != null && datePhrase.value != null) {
    error ??= 'Use the repeating weekday on its own.';
  } else if (repeatedDate != null && firstRepeat == null) {
    error ??= 'That date is skipped in your device’s time zone.';
  } else if (allDay.value &&
      (startClock != null || duration.value != null || zone != null)) {
    error ??= 'Use only a date for an all-day event.';
  } else if (!allDay.value && startClock == null && repeatWeekday != null) {
    error ??= 'Enter a start time or “all day” for this repeating event.';
  } else if (zone != null && startClock == null) {
    error ??= 'Enter a start time with the time zone.';
  } else if (endClock != null && duration.value != null) {
    error ??= 'Choose a time range or a duration.';
  }

  DateTime? start;
  DateTime? end;
  if (error == null && !allDay.value && startMinute != null) {
    final compatibleDayPart =
        dayPart == null ||
        (dayPart[2]!.toLowerCase() == 'morning') == (startMinute < 12 * 60);
    final resolvedStart = compatibleDayPart
        ? _atMinute(effectiveDate, startMinute, zone: zone)
        : (
            time: null,
            error: 'Check the time of day, using am, pm or a 24-hour time.',
          );
    start = resolvedStart.time;
    if (start == null) {
      error = resolvedStart.error;
    } else if (endMinute != null && endMinute == startMinute) {
      error ??= 'Enter a different end time.';
    } else if (endMinute != null &&
        endMinute < startMinute &&
        !_isOvernight(startMinute, endMinute)) {
      error ??= 'Enter a later end time or use an evening-to-morning range.';
    } else if (endMinute != null) {
      final endDate = endMinute < startMinute
          ? _plusDays(effectiveDate, 1, utc: zone != null)
          : effectiveDate;
      final resolvedEnd = _atMinute(endDate, endMinute, zone: zone);
      end = resolvedEnd.time;
      if (end == null || !end.isAfter(start)) {
        error = resolvedEnd.error ?? _invalidTime;
      }
    } else {
      final length =
          duration.value ??
          (repeatWeekday != null || zone != null
              ? const Duration(hours: 1)
              : null);
      if (length != null) {
        if (repeatWeekday == null) {
          end = start.add(length);
        } else {
          final wallEnd = DateTime.utc(
            effectiveDate.year,
            effectiveDate.month,
            effectiveDate.day,
            0,
            startMinute,
          ).add(length);
          final resolvedEnd = _atMinute(
            wallEnd,
            wallEnd.hour * 60 + wallEnd.minute,
            zone: zone,
          );
          end = resolvedEnd.time;
          if (end == null) {
            error = resolvedEnd.error;
          } else if (end.difference(start) != length) {
            error = 'Enter an explicit end time across a clock change.';
          }
        }
      }
    }
  }

  return EventCaptureText(
    title: datePhrase.text,
    date: effectiveDate,
    start: start,
    end: end,
    duration: duration.value,
    allDay: allDay.value,
    location: place.value,
    repeatWeekday: repeatWeekday,
    zone: zone,
    hasExplicitDate: datePhrase.value != null || repeatWeekday != null,
    error: error,
  );
}

TaskCaptureText parseTaskCapture(
  String input, {
  required DateTime date,
  DateTime? now,
  bool voiceTranscript = false,
}) {
  final text = input.trim();
  if (taskEntryUsesRepeat(text)) {
    return TaskCaptureText(
      title: text,
      error:
          'Open Capture review for this repeat, or set Repeat on a saved task.',
    );
  }
  final reference = _day(now?.toLocal() ?? date);
  // A task clock belongs to a deadline only when it directly follows a date.
  // A single bare hour in that position uses the device's 24-hour clock.
  final suffix = _taskDeadlineClock.firstMatch(text);
  if (suffix != null && !_quoted(text, suffix)) {
    final beforeClock = text.substring(0, suffix.start);
    final qualifier = _taskDeadlineQualifier.firstMatch(beforeClock);
    final dateText = beforeClock
        .substring(0, qualifier?.start ?? beforeClock.length)
        .replaceFirst(_taskDeadlineSeparator, '');
    final dateAtEnd = _taskDeadlineDate.firstMatch(dateText);
    if (dateAtEnd != null && !_quoted(dateText, dateAtEnd)) {
      final phrase = _takeDate(dateText, reference);
      if (phrase.error case final error?) {
        return TaskCaptureText(title: text, error: error);
      }
      final dueDate = phrase.value;
      final title = phrase.text.replaceFirst(_taskDeadlineSeparator, '');
      if (dueDate == null || title.isEmpty) return TaskCaptureText(title: text);
      if (suffix[2] != null) {
        return TaskCaptureText(
          title: text,
          error: 'Enter the deadline in your device’s time zone.',
        );
      }
      final connector = qualifier?[0]?.trim().toLowerCase();
      if (connector != null && connector != 'at' && connector != 'by') {
        return TaskCaptureText(
          title: text,
          error: 'Enter an exact deadline time.',
        );
      }
      final clock = _parseClock(suffix[1]!);
      if (clock == null) {
        return TaskCaptureText(title: text, error: _invalidTime);
      }
      final resolved = _atMinute(dueDate, clock.minutes);
      final dateQualifier = _dateQualifier
          .firstMatch(dateText.substring(0, dateAtEnd.start))
          ?.group(0)
          ?.trim()
          .toLowerCase();
      return resolved.time == null
          ? TaskCaptureText(title: text, error: resolved.error)
          : TaskCaptureText(
              title: title,
              dueDate: dueDate,
              dueAt: resolved.time,
              hasExplicitDeadline:
                  connector == 'by' ||
                  dateQualifier == 'by' ||
                  (dateQualifier?.startsWith('due') ?? false),
            );
    }
  }
  final phrase = _takeDate(text, reference, spokenRelativeDay: voiceTranscript);
  if (phrase.value == null || phrase.text.isEmpty) {
    return TaskCaptureText(title: text);
  }
  return TaskCaptureText(title: phrase.text, dueDate: phrase.value);
}

DateTime? parseCaptureTime(String input, {required DateTime date}) {
  final value = _parseClock(input.trim().replaceFirst(_timeQualifier, ''));
  return value == null ? null : _atMinute(_day(date), value.minutes).time;
}

/// Resolves a complete numeric date without assuming a regional date order.
DateTime? parseCaptureNumericDate(String text) => _captureNumericDate(text);

DateTime? _captureNumericDate(String text, {bool utc = false}) {
  if (_yearFirstDate.firstMatch(text) case final date?) {
    return _validatedDay(
      int.parse(date[1]!),
      int.parse(date[3]!),
      int.parse(date[4]!),
      utc: utc,
    );
  }
  final date = _trailingYearDate.firstMatch(text);
  if (date == null) return null;
  final first = int.parse(date[1]!);
  final second = int.parse(date[2]!);
  final year = int.parse(date[3]!);
  if (first == second || second > 12) {
    return _validatedDay(year, first, second, utc: utc);
  }
  if (first > 12) return _validatedDay(year, second, first, utc: utc);
  return null;
}

const _invalidDate = 'Enter a valid date, such as tomorrow or 2026-11-24.';
const _invalidTime = 'Enter a valid time, such as 18:30 or 6:30pm.';
const _unavailableWallTime =
    'That time is skipped on this date. Choose another time.';
const _ambiguousWallTime =
    'That time occurs twice on this date. Choose an unambiguous time.';
const _invalidDuration = 'Enter a duration from 1 minute to 24 hours.';
const _weekday =
    r'mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?';
const _month =
    r'jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?';
const _dayNumber = r'\d{1,2}(?:st|nd|rd|th)?';
const _yearSuffix = r'(?:[,]?\s+\d{4})?';
const _yearFirstPattern = r'(?:\d{4}-\d{1,2}-\d{1,2}|\d{4}/\d{1,2}/\d{1,2})';
const _trailingYearPattern = r'\d{1,2}/\d{1,2}/\d{4}';
const _monthFirstPattern = '(?:$_month)\\.?[ \\t]+$_dayNumber$_yearSuffix';
const _dayFirstPattern = '$_dayNumber[ \\t]+(?:$_month)\\.?$_yearSuffix';
const _datePattern =
    '(?:$_yearFirstPattern|$_trailingYearPattern|$_monthFirstPattern|$_dayFirstPattern|today|tomorrow|yesterday|(?:next[ \\t]+|this[ \\t]+)?(?:$_weekday)\\.?)';
final _dates = RegExp(
  '(?<![\\w/:-])$_datePattern(?![\\w/:-])',
  caseSensitive: false,
);
final _dateOnly = RegExp('^$_datePattern\$', caseSensitive: false);
final _monthFirst = RegExp(
  '^($_month)\\.?[ \\t]+(\\d{1,2})(?:st|nd|rd|th)?(?:[,]?\\s+(\\d{4}))?\$',
  caseSensitive: false,
);
final _dayFirst = RegExp(
  '^(\\d{1,2})(?:st|nd|rd|th)?[ \\t]+($_month)\\.?(?:[,]?\\s+(\\d{4}))?\$',
  caseSensitive: false,
);
final _yearFirstDate = RegExp(r'^(\d{4})([-/])(\d{1,2})\2(\d{1,2})$');
final _trailingYearDate = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$');
final _dateQualifier = RegExp(
  r'(?:^|\s)(?:on|by|for|due(?:\s+(?:by|on))?:?)[ \t]+$',
  caseSensitive: false,
);
final _spokenDayQualifier = RegExp(r'(?:^|\s)at[ \t]+$', caseSensitive: false);
final _relativeDay = RegExp(
  r'^(?:today|tomorrow|yesterday)$',
  caseSensitive: false,
);
final _schedulePunctuation = RegExp(r'^[\s,;.!?]*$');
final _taskDeadlineDate = RegExp(
  '(?<![\\w/:-])$_datePattern\\.?\$',
  caseSensitive: false,
);
final _taskDeadlineSeparator = RegExp(r'[ \t,;:–—-]+$');
final _taskDeadlineQualifier = RegExp(
  r'(?<![\w/])(?:at|by|about|around|roughly|approximately|before|after)[ \t]*$',
  caseSensitive: false,
);
final _doubleQuotes = RegExp(r'"[^"]*"|“[^”]*”');
final _vagueDayPartSuffix = RegExp(
  '(?<![\\w/:-])$_datePattern([ \\t]+(?:(?:in|during)[ \\t]+(?:the[ \\t]+)?)?'
  '(?:(?:early|late)[ \\t]+)?(morning|afternoon|evening)[.,;]?[ \\t]*)\$',
  caseSensitive: false,
);
final _unresolvedEventDate = RegExp(
  r'(?<![\w/:-])(?:\d{1,2}(?:[-/.]\d{1,2})(?:[-/.]\d{2,4})?'
  r'|\d{1,2}(?:st|nd|rd|th)'
  r'|(?:this|next|last)[ \t]+(?:week|weekend|month|year)'
  r'|in[ \t]+\d+[ \t]+(?:days?|weeks?|months?|years?))'
  r'(?![\w/:-])',
  caseSensitive: false,
);

bool _hasUnresolvedEventDate(String text, {required bool hasSchedulingCue}) =>
    _unquotedMatches(_unresolvedEventDate, text).any((match) {
      final before = text.substring(0, match.start);
      final after = text.substring(match.end);
      return _dateQualifier.hasMatch(before) ||
          (_schedulePunctuation.hasMatch(after) &&
              (hasSchedulingCue || match[0]!.contains('/')));
    });

({String text, DateTime? value, String? error}) _takeDate(
  String text,
  DateTime reference, {
  bool allowLeading = false,
  bool spokenRelativeDay = false,
}) {
  final matches = <({int start, int end, String token})>[];
  for (final match in _unquotedMatches(_dates, text)) {
    final token = match[0]!;
    final before = text.substring(0, match.start);
    final after = text.substring(match.end);
    final terminal = _schedulePunctuation.hasMatch(after);
    final qualifier =
        _dateQualifier.firstMatch(before) ??
        (spokenRelativeDay && terminal && _relativeDay.hasMatch(token)
            ? _spokenDayQualifier.firstMatch(before)
            : null);
    final leading = allowLeading && before.trim().isEmpty;
    if (terminal ||
        leading ||
        qualifier != null ||
        _yearFirstDate.hasMatch(token)) {
      matches.add((
        start: qualifier?.start ?? match.start,
        end: terminal ? text.length : match.end,
        token: token,
      ));
    }
  }
  if (matches.isEmpty) return (text: text, value: null, error: null);
  final selected = matches.last;
  final precedingDate =
      matches.length == 1 &&
      _dates.allMatches(text.substring(0, selected.start)).any((match) {
        final remaining = text.substring(match.end, selected.start);
        return _schedulePunctuation.hasMatch(remaining);
      });
  if (matches.length > 1 || precedingDate) {
    return (text: text, value: null, error: 'Enter one date for this item.');
  }
  final value = _parseDate(selected.token, reference);
  if (value == null) return (text: text, value: null, error: _invalidDate);
  return (
    text: _remove(text, selected.start, selected.end),
    value: value,
    error: null,
  );
}

DateTime? _parseDate(String text, DateTime reference) {
  if (!_dateOnly.hasMatch(text)) return null;
  final lower = text.toLowerCase();
  switch (lower) {
    case 'today':
      return reference;
    case 'tomorrow':
      return _validatedShift(reference, 1);
    case 'yesterday':
      return _validatedShift(reference, -1);
  }

  if (_yearFirstDate.hasMatch(lower) || _trailingYearDate.hasMatch(lower)) {
    return _captureNumericDate(lower, utc: reference.isUtc);
  }

  final monthFirst = _monthFirst.firstMatch(lower);
  final dayFirst = _dayFirst.firstMatch(lower);
  if (monthFirst != null || dayFirst != null) {
    final match = monthFirst ?? dayFirst!;
    final month =
        const [
          'jan',
          'feb',
          'mar',
          'apr',
          'may',
          'jun',
          'jul',
          'aug',
          'sep',
          'oct',
          'nov',
          'dec',
        ].indexOf(match[monthFirst == null ? 2 : 1]!.substring(0, 3)) +
        1;
    final day = int.parse(match[monthFirst == null ? 1 : 2]!);
    final year = int.tryParse(match[3] ?? '') ?? reference.year;
    return _validatedDay(year, month, day, utc: reference.isUtc);
  }

  final words = lower.split(RegExp(r'\s+'));
  final dayName = words.last.substring(0, 3);
  final weekday =
      const ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'].indexOf(dayName) +
      1;
  final distance = (weekday - reference.weekday) % 7;
  return _validatedShift(
    reference,
    words.first == 'next' && distance == 0 ? 7 : distance,
  );
}

DateTime _day(DateTime value, {bool utc = false}) =>
    _plusDays(value, 0, utc: utc);

DateTime _plusDays(DateTime value, int amount, {bool utc = false}) => (utc
    ? DateTime.utc
    : DateTime.new)(value.year, value.month, value.day + amount);

DateTime? _validatedShift(DateTime value, int amount) {
  final civil = DateTime.utc(value.year, value.month, value.day + amount);
  return _validatedDay(civil.year, civil.month, civil.day, utc: value.isUtc);
}

DateTime? _validatedDay(int year, int month, int day, {bool utc = false}) {
  if (year < 1 ||
      year > 9999 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > 31) {
    return null;
  }
  final value = (utc ? DateTime.utc : DateTime.new)(year, month, day);
  return value.year == year && value.month == month && value.day == day
      ? value
      : null;
}

({DateTime? time, String? error}) _atMinute(
  DateTime date,
  int minute, {
  CalendarEntryZone? zone,
}) {
  final wall = DateTime.utc(date.year, date.month, date.day, 0, minute);
  final matches = zone?.instantsAt(wall) ?? deviceCalendarInstantsAt(wall);
  return switch (matches) {
    [] => (time: null, error: _unavailableWallTime),
    [final time] => (time: time, error: null),
    _ => (time: null, error: _ambiguousWallTime),
  };
}

final _locationSuffix = RegExp(
  r'(?:^|\s)(?:@\s*|location:\s*)([^\n]+)$',
  caseSensitive: false,
);
const _zoneId =
    r'(?:Africa|America|Antarctica|Arctic|Asia|Atlantic|Australia|Brazil|Canada|Chile|Etc|Europe|Indian|Mexico|Pacific|US)(?:/[A-Za-z0-9_+\-]+){1,2}';
const _commonZones =
    r'(?:UTC|GMT|BST|CET|CEST|EET|EEST|EST|EDT|CST|CDT|MST|MDT|PST|PDT|AKST|AKDT|HST|IST|JST|KST|AEST|AEDT|ACST|ACDT|AWST|NZST|NZDT)';
final _zoneLike = RegExp('^(?:$_zoneId|$_commonZones)\$', caseSensitive: false);
final _explicitZoneSuffix = RegExp(
  '(?:^|\\s)@[ \\t]*(?:$_zoneId|$_commonZones)'
  '(?:[ \\t]+/[^\\n]+)?[ \\t]*[,.!?]?\$',
  caseSensitive: false,
);

({String text, String? value}) _takeLocation(String text) {
  final location = _locationSuffix.firstMatch(text);
  if (location == null || _quoted(text, location)) {
    return (text: text, value: null);
  }
  final value = location[1]!.trim();
  if (value.isEmpty ||
      _zoneLike.hasMatch(value) ||
      _explicitZoneSuffix.matchAsPrefix(text, location.start) != null) {
    return (text: text, value: null);
  }
  return (text: _remove(text, location.start, location.end), value: value);
}

const _durationUnit = r'hours?|hrs?|h|minutes?|mins?|m';
const _durationPart = '([+-]?\\d+(?:\\.\\d+)?)[ \\t]*($_durationUnit)';
final _duration = RegExp(
  '\\bfor[ \\t]+((?:$_durationPart(?:[ \\t]+|\\b))+)',
  caseSensitive: false,
);
final _durationValues = RegExp(_durationPart, caseSensitive: false);

({String text, Duration? value, String? error}) _takeDuration(String text) {
  final matches = _unquotedMatches(_duration, text).toList();
  if (matches.isEmpty) return (text: text, value: null, error: null);
  if (matches.length > 1) {
    return (
      text: text,
      value: null,
      error: 'Enter one duration for this event.',
    );
  }
  final match = matches.single;
  var minutes = 0.0;
  for (final part in _durationValues.allMatches(match[1]!)) {
    final amount = double.tryParse(part[1]!) ?? 0;
    if (amount <= 0) return (text: text, value: null, error: _invalidDuration);
    minutes += amount * (part[2]!.toLowerCase().startsWith('h') ? 60 : 1);
  }
  if (!minutes.isFinite ||
      minutes < 1 ||
      minutes > 1440 ||
      minutes != minutes.truncate()) {
    return (text: text, value: null, error: _invalidDuration);
  }
  return (
    text: _remove(text, match.start, match.end),
    value: Duration(minutes: minutes.toInt()),
    error: null,
  );
}

final _allDay = RegExp(r'\ball[ -]+day\b', caseSensitive: false);

({String text, bool value}) _takeAllDay(
  String text,
  DateTime reference, {
  bool allowLeading = false,
}) {
  for (final match in _unquotedMatches(_allDay, text)) {
    final before = text.substring(0, match.start).trim();
    final after = text.substring(match.end).trim();
    if (after.isEmpty ||
        _parseDate(before, reference) != null ||
        _parseDate(after, reference) != null ||
        (before.isEmpty && (allowLeading || _dates.hasMatch(after)))) {
      return (text: _remove(text, match.start, match.end), value: true);
    }
  }
  return (text: text, value: false);
}

const _spokenClockSuffix = r"[ \t]+o(?:['’‘ʼ]|[ \t]*)clock";
const _clockAtom =
    '(?:\\d{1,3}(?::\\d{0,3})?(?:$_spokenClockSuffix)?'
    '(?:[ \\t]*[ap]\\.?m\\.?)?|noon|midnight)';
const _zoneSuffix =
    '(?:[ \\t]*(?:Z|[+−]\\d{2}:?\\d{2}|-\\d{4})(?![\\w:])'
    '|[ \\t]+(?:(?:in|@)[ \\t]*)?(?:$_zoneId|$_commonZones)\\b)';
final _spokenClock = RegExp(_spokenClockSuffix, caseSensitive: false);
final _taskDeadlineClock = RegExp(
  '(?<![\\w:/])($_clockAtom)($_zoneSuffix)?[ \\t]*[,.!?;]?[ \\t]*\$',
  caseSensitive: false,
);
final _zoneAfterClock = RegExp(
  '(?<![\\w:])$_clockAtom$_zoneSuffix',
  caseSensitive: false,
);
final _zoneAfterDate = RegExp(
  '(?<![\\w/:-])$_datePattern$_zoneSuffix',
  caseSensitive: false,
);
final _isoDateTime = RegExp(
  r'\b\d{4}-\d{1,2}-\d{1,2}T\d{1,2}:\d{2}',
  caseSensitive: false,
);
final _approximateClock = RegExp(
  '\\b(?:about|around|roughly|approximately|before|after|by)[ \\t]+($_clockAtom)(?![\\w:])',
  caseSensitive: false,
);

bool _isUnresolvedZone(String text) => [
  _zoneAfterClock,
  _zoneAfterDate,
  _isoDateTime,
  _explicitZoneSuffix,
].any((pattern) => _unquotedMatches(pattern, text).isNotEmpty);

final _clock = RegExp(
  r'^(\d{1,2})(?::(\d{2}))?(?:[ \t]*([ap])\.?m\.?)?$',
  caseSensitive: false,
);
const _startLabel = r'(?:start(?:s|\s+time)?|begin(?:s)?)(?:\s+at)?|at|from';
const _endLabel =
    r'(?:end(?:s|\s+time)?|finish(?:es)?)(?:\s+at)?|to|until|through';
const _clockLabelGap = r'(?:[ \t]*:[ \t]*|[ \t]+)';
final _timeQualifier = RegExp(
  '^(?:$_startLabel|$_endLabel)$_clockLabelGap',
  caseSensitive: false,
);
final _endClockLabel = RegExp('^(?:$_endLabel)\$', caseSensitive: false);
final _clockJoin = RegExp(r'^[,;]?\s*and\s*$', caseSensitive: false);
final _clockDateQualifier = RegExp(r'^on[ \t]+', caseSensitive: false);
final _period = RegExp(r'[ap]\.?m\.?$', caseSensitive: false);
final _range = RegExp(
  '(?<![\\w:/–—-])(?:($_startLabel|$_endLabel)$_clockLabelGap)?($_clockAtom)[ \\t]*(?:[-–—]|[ \\t]+(?:to|until|through)[ \\t]+)[ \\t]*($_clockAtom)(?![\\w:/–—-])',
  caseSensitive: false,
);
final _singleTime = RegExp(
  '(?<![\\w:/–—-])(?:($_startLabel|$_endLabel)$_clockLabelGap)?($_clockAtom)(?![\\w:/–—-])',
  caseSensitive: false,
);

class _Clock {
  const _Clock(
    this.minutes, {
    this.fixedPeriod = false,
    this.inferPeriod = false,
  });

  final int minutes;
  final bool fixedPeriod;
  final bool inferPeriod;
}

_Clock? _parseClock(String text) {
  final raw = text.replaceFirst(_spokenClock, '').toLowerCase();
  if (raw == 'noon') return const _Clock(12 * 60, fixedPeriod: true);
  if (raw == 'midnight') return const _Clock(0, fixedPeriod: true);
  final match = _clock.firstMatch(raw);
  if (match == null) return null;
  final hour = int.parse(match[1]!);
  final minute = int.tryParse(match[2] ?? '') ?? 0;
  final period = match[3];
  if (minute > 59 || hour > 23 || (period != null && (hour < 1 || hour > 12))) {
    return null;
  }
  if (period != null) {
    return _Clock(
      (hour % 12 + (period == 'p' ? 12 : 0)) * 60 + minute,
      fixedPeriod: true,
    );
  }
  return _Clock(
    hour * 60 + minute,
    inferPeriod: hour >= 1 && hour <= 12 && !match[1]!.startsWith('0'),
  );
}

bool _strongClock(String token) =>
    token.contains(':') || _period.hasMatch(token);

bool _namedClock(String token) =>
    token.toLowerCase() == 'noon' ||
    token.toLowerCase() == 'midnight' ||
    _spokenClock.hasMatch(token);

bool _qualifiedRange(Match match) {
  final first = match[2]!;
  final second = match[3]!;
  return match[1] != null ||
      _strongClock(first) ||
      _strongClock(second) ||
      _namedClock(first) ||
      _namedClock(second);
}

({String text, _Clock? start, _Clock? end, String? error}) _takeClocks(
  String text,
  DateTime reference,
) {
  final approximate = _approximateClock.allMatches(text).any((match) {
    if (_quoted(text, match)) return false;
    final token = match[1]!;
    if (_strongClock(token) || _namedClock(token)) return true;
    final range = _range.matchAsPrefix(text, match.end - token.length);
    return range != null && _qualifiedRange(range);
  });
  if (approximate) {
    return (
      text: text,
      start: null,
      end: null,
      error: 'Enter an exact start and end time.',
    );
  }
  final ranges = _range
      .allMatches(text)
      .where((match) => _qualifiedRange(match) && !_quoted(text, match))
      .toList();
  if (ranges.length > 1) {
    return (
      text: text,
      start: null,
      end: null,
      error: 'Enter one time range for this event.',
    );
  }
  final range = ranges.singleOrNull;
  final remaining = range == null
      ? text
      : _remove(text, range.start, range.end);
  final singles = _singleTime.allMatches(remaining).where((match) {
    final raw = match[2]!;
    final trailing = _schedulePunctuation.hasMatch(
      remaining.substring(match.end),
    );
    return !_quoted(remaining, match) &&
        (match[1] != null ||
            _strongClock(raw) ||
            (_namedClock(raw) && trailing));
  }).toList();

  if (range != null) {
    if (_endClockLabel.hasMatch(range[1] ?? '')) {
      return (
        text: text,
        start: null,
        end: null,
        error: 'Enter one start time and one end time.',
      );
    }
    final start = _parseClock(range[2]!);
    final end = _parseClock(range[3]!);
    if (start == null || end == null) {
      return (text: text, start: null, end: null, error: _invalidTime);
    }
    if (singles.isNotEmpty) {
      return (
        text: text,
        start: null,
        end: null,
        error: 'Enter one time range for this event.',
      );
    }
    if (_needsRangePeriod(range[2]!, range[3]!)) {
      return (text: text, start: null, end: null, error: _clarifyRangePeriod);
    }
    return (text: remaining, start: start, end: end, error: null);
  }
  if (singles.isEmpty) return (text: text, start: null, end: null, error: null);
  if (singles.length > 2) {
    return (
      text: text,
      start: null,
      end: null,
      error: 'Enter up to two times for this event.',
    );
  }
  final first = singles.first;
  final last = singles.last;
  final endFirst = _endClockLabel.hasMatch(first[1] ?? '');
  final endLast = _endClockLabel.hasMatch(last[1] ?? '');
  if (endFirst && (singles.length == 1 || endLast || last[1] == null)) {
    return (
      text: text,
      start: null,
      end: null,
      error: 'Enter both a start time and an end time.',
    );
  }
  final startToken = (endFirst ? last : first)[2]!;
  final endToken = singles.length == 2 ? (endFirst ? first : last)[2]! : null;
  final start = _parseClock(startToken);
  final end = endToken == null ? null : _parseClock(endToken);
  if (start == null || (singles.length == 2 && end == null)) {
    return (text: text, start: null, end: null, error: _invalidTime);
  }
  if (end != null) {
    final firstStarts = first[1]?.toLowerCase();
    final lastStarts = last[1]?.toLowerCase();
    bool explicitStart(String? label) =>
        label != null && label != 'at' && !_endClockLabel.hasMatch(label);
    if (explicitStart(firstStarts) && explicitStart(lastStarts)) {
      return (
        text: text,
        start: null,
        end: null,
        error: 'Enter one start time for this event.',
      );
    }
    final between = text.substring(first.end, last.start).trim();
    final join =
        _schedulePunctuation.hasMatch(between) ||
        ((endFirst || endLast) && _clockJoin.hasMatch(between));
    final explicitClockPair =
        first[1] == null &&
        last[1] == null &&
        _strongClock(startToken) &&
        _strongClock(endToken!);
    if (!join &&
        !explicitClockPair &&
        _parseDate(between.replaceFirst(_clockDateQualifier, ''), reference) ==
            null) {
      return (
        text: text,
        start: null,
        end: null,
        error: 'Use a dash between the start and end times.',
      );
    }
    if (_needsRangePeriod(startToken, endToken!)) {
      return (text: text, start: null, end: null, error: _clarifyRangePeriod);
    }
    if (join) {
      return (
        text: _remove(text, first.start, last.end),
        start: start,
        end: end,
        error: null,
      );
    }
  }
  var rest = text;
  for (final match in singles.reversed) {
    rest = _remove(rest, match.start, match.end);
  }
  return (text: rest, start: start, end: end, error: null);
}

const _clarifyRangePeriod =
    'Use 24-hour times or include am or pm in the range.';
final _bareTwelveHourClock = RegExp(r'^(?:[1-9]|1[0-2])$');

bool _needsRangePeriod(String start, String end) =>
    _bareTwelveHourClock.hasMatch(start.replaceFirst(_spokenClock, '')) &&
    _bareTwelveHourClock.hasMatch(end.replaceFirst(_spokenClock, ''));

(int, int?) _resolveRange(_Clock start, _Clock? end) {
  if (end == null) return (start.minutes, null);
  if (start.inferPeriod && end.fixedPeriod) {
    return (
      _nearestPeriod(start.minutes, end.minutes, start: true),
      end.minutes,
    );
  }
  if (end.inferPeriod && start.fixedPeriod) {
    return (
      start.minutes,
      _nearestPeriod(end.minutes, start.minutes, start: false),
    );
  }
  return (start.minutes, end.minutes);
}

int _nearestPeriod(int clock, int anchor, {required bool start}) {
  final morning = clock % (12 * 60);
  final evening = morning + 12 * 60;
  int distance(int candidate) =>
      (start ? anchor - candidate : candidate - anchor) % (24 * 60);
  return distance(morning) <= distance(evening) ? morning : evening;
}

bool _isOvernight(int start, int end) =>
    (start >= 12 * 60 || end == 0) &&
    end < 12 * 60 &&
    24 * 60 - start + end <= 16 * 60;

bool _quoted(String text, RegExpMatch match) => _doubleQuotes
    .allMatches(text)
    .any((quote) => match.start >= quote.start && match.end <= quote.end);

Iterable<RegExpMatch> _unquotedMatches(RegExp pattern, String text) sync* {
  final matches = pattern.allMatches(text).iterator;
  if (!matches.moveNext()) return;
  // Both streams are ordered. Ignore only matches fully inside a quote.
  final quotes = _doubleQuotes.allMatches(text).iterator;
  var hasQuote = quotes.moveNext();
  do {
    final match = matches.current;
    while (hasQuote && quotes.current.end < match.start) {
      hasQuote = quotes.moveNext();
    }
    if (!hasQuote ||
        match.start < quotes.current.start ||
        match.end > quotes.current.end) {
      yield match;
    }
  } while (matches.moveNext());
}

String _remove(String text, int start, int end) {
  final before = text.substring(0, start).trimRight();
  final after = text.substring(end).trimLeft();
  if (before.isEmpty) return after;
  if (after.isEmpty) return before.replaceFirst(RegExp(r'\s*[,;]\s*$'), '');
  return '$before $after';
}
