part of 'calendar_page.dart';

enum CalendarAgendaCoverage { complete, loading, incomplete }

const _calendarAgendaDayCount = 14;

DateTime calendarAgendaLastDay(DateTime anchor) =>
    DateUtils.addDaysToDate(anchor, _calendarAgendaDayCount - 1);

typedef _CalendarAgendaSnapshot = ({
  CalendarEventIndex<CalendarEvent> index,
  CalendarAgendaCoverage coverage,
});

typedef _CalendarDateSelection = ({DateTime date, CalendarEvent? event});

class _CalendarDateNavigator extends StatelessWidget {
  const _CalendarDateNavigator({
    required this.anchor,
    required this.navigationStep,
    required this.colors,
    required this.snapshot,
    required this.groupTitle,
    this.groupEventIds,
  });

  final DateTime anchor;
  final int navigationStep;
  final _CalendarColors colors;
  final ValueNotifier<_CalendarAgendaSnapshot> snapshot;
  final String groupTitle;
  final Set<String>? groupEventIds;

  void _select(BuildContext context, DateTime date, {CalendarEvent? event}) =>
      Navigator.pop(context, (date: date, event: event));

  Future<void> _chooseDate(BuildContext context) async {
    final date = await showDialog<DateTime>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => DatePickerDialog(
        initialDate: anchor,
        firstDate: DateTime(anchor.year - 100),
        lastDate: DateTime(anchor.year + 100, 12, 31),
      ),
    );
    if (context.mounted && date != null) _select(context, date);
  }

  Widget _navigation(BuildContext context) {
    final today = MaterialLocalizations.of(context).currentDateLabel;
    final unit = navigationStep == 1 ? 'day' : 'week';
    final ltr = Directionality.of(context) == TextDirection.ltr;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (direction, label) in [(-1, 'Previous'), (1, 'Next')])
          IconButton(
            tooltip: '$label $unit',
            icon: Icon(
              (direction < 0) == ltr
                  ? Icons.chevron_left_rounded
                  : Icons.chevron_right_rounded,
            ),
            onPressed: () => _select(
              context,
              DateUtils.addDaysToDate(anchor, direction * navigationStep),
            ),
          ),
        TextButton(
          onPressed: () => _select(context, DateUtils.dateOnly(DateTime.now())),
          child: Text(today),
        ),
        TextButton(
          onPressed: () => _chooseDate(context),
          child: const Text('Choose a date'),
        ),
      ],
    );
  }

  Widget _dayHeading(BuildContext context, DateTime day) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton(
      onPressed: () => _select(context, day),
      style: TextButton.styleFrom(
        foregroundColor: colors.ink,
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      child: Text(
        MaterialLocalizations.of(context).formatFullDate(day),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
  );

  Widget _eventRow(BuildContext context, DateTime day, CalendarEvent event) {
    final localization = MaterialLocalizations.of(context);
    final (visualTime, spokenTime) = _eventTime(context, event);
    final crossingDate = !DateUtils.isSameDay(
      event.start.toLocal(),
      event.end.toLocal(),
    );
    final (time, spoken) = switch ((event.allDay, crossingDate)) {
      (true, _) => ('All day', 'All day'),
      (false, false) => (visualTime, spokenTime),
      (false, true) => (
        '${localization.formatShortMonthDay(event.start.toLocal())} · $visualTime · ${localization.formatShortMonthDay(event.end.toLocal())}',
        '${localization.formatFullDate(event.start.toLocal())}, $spokenTime, ${localization.formatFullDate(event.end.toLocal())}',
      ),
    };
    return ListTile(
      leading: ExcludeSemantics(
        child: Icon(Icons.circle, size: 9, color: colors.event(event).edge),
      ),
      title: Text(event.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        time,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        semanticsLabel: spoken,
      ),
      onTap: () => _select(context, day, event: event),
    );
  }

  Widget _coverageMessage(String message) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 10, 14),
    child: Semantics(
      liveRegion: true,
      child: Text(message, style: TextStyle(color: colors.muted)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final group = groupEventIds;
    final title = group == null ? '14-day agenda' : groupTitle;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: group == null ? 'Calendar agenda' : title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
        child: ValueListenableBuilder(
          valueListenable: snapshot,
          builder: (context, data, _) {
            final last = group == null ? calendarAgendaLastDay(anchor) : anchor;
            final end = DateUtils.addDaysToDate(last, 1);
            final groups = <DateTime, List<CalendarEvent>>{};
            for (final event in data.index.overlapping(anchor, end)) {
              if (group != null && !group.contains(event.id)) continue;
              final start = event.start.toLocal();
              final day = start.isBefore(anchor)
                  ? anchor
                  : DateUtils.dateOnly(start);
              (groups[day] ??= []).add(event);
            }
            return CustomScrollView(
              key: const ValueKey('calendar-agenda-scroll'),
              slivers: [
                SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: 10),
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                if (group == null)
                  SliverToBoxAdapter(child: _navigation(context)),
                if (group == null &&
                    data.coverage != CalendarAgendaCoverage.complete)
                  SliverToBoxAdapter(
                    child: _coverageMessage(
                      data.coverage == CalendarAgendaCoverage.loading
                          ? 'Loading more calendar events…'
                          : 'Some calendars couldn’t be loaded.',
                    ),
                  )
                else if (groups.isEmpty)
                  SliverToBoxAdapter(
                    child: _coverageMessage(
                      group == null
                          ? 'No events in the next 14 days.'
                          : 'These events are unavailable.',
                    ),
                  ),
                for (final MapEntry(key: day, value: events) in groups.entries)
                  SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(child: _dayHeading(context, day)),
                      SliverList.builder(
                        itemCount: events.length,
                        itemBuilder: (context, index) =>
                            _eventRow(context, day, events[index]),
                      ),
                    ],
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 22)),
              ],
            );
          },
        ),
      ),
    );
  }
}
