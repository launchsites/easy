part of 'calendar_page.dart';

typedef _TimelineHit = ({_DayAxis axis, int minute});
typedef _SavedEventPreview = ({
  _TimelineHit hit,
  CalendarEvent event,
  DateTimeRange? range,
});

enum _SavedEventAction { move, resizeStart, resizeEnd }

class _SavedEventDrag extends StatefulWidget {
  const _SavedEventDrag({
    required this.placement,
    required this.axis,
    required this.hit,
    required this.onPreview,
    required this.onProposed,
    required this.accent,
    required this.child,
    super.key,
  });

  final _TimelinePlacement placement;
  final _DayAxis axis;
  final _TimelineHit? Function(Offset) hit;
  final ValueChanged<_SavedEventPreview?> onPreview;
  final ValueChanged<DateTimeRange> onProposed;
  final Color accent;
  final Widget child;

  @override
  State<_SavedEventDrag> createState() => _SavedEventDragState();
}

class _SavedEventDragState extends State<_SavedEventDrag> {
  _SavedEventAction? _hover;
  ({_SavedEventAction action, CalendarEvent original, int anchor})? _drag;

  _SavedEventAction? _actionAt(double y, double height) {
    final original = widget.placement.event;
    final edge = math.min(8.0, height / 3);
    final hasStart = !original.start.isBefore(widget.axis.date);
    final hasEnd = !original.end.isAfter(widget.axis.end);
    if (hasStart && y <= edge) return _SavedEventAction.resizeStart;
    if (hasEnd && y >= height - edge) return _SavedEventAction.resizeEnd;
    return hasStart ? _SavedEventAction.move : null;
  }

  void _start(DragStartDetails details, double height) {
    final action = _actionAt(details.localPosition.dy, height);
    final hit = widget.hit(details.globalPosition);
    if (action == null || hit == null || hit.axis.date != widget.axis.date) {
      return;
    }
    setState(
      () => _drag = (
        action: action,
        original: widget.placement.event,
        anchor: hit.minute,
      ),
    );
  }

  _SavedEventPreview? _proposal(Offset position) {
    final drag = _drag;
    final hit = widget.hit(position);
    final event = widget.placement.event;
    if (drag == null || hit == null || !identical(drag.original, event)) {
      return null;
    }
    final edge = drag.action == _SavedEventAction.resizeEnd
        ? event.end
        : event.start;
    const step = 15;
    final delta = ((hit.minute - drag.anchor) / step).round() * step;
    if (delta == 0 && hit.axis.date == widget.axis.date) return null;
    final minute = widget.axis.position(edge) + delta;
    final slot = minute < 0 || minute > hit.axis.minutes
        ? null
        : hit.axis.instantAt(minute);
    DateTimeRange? range;
    if (slot != null) {
      final target = slot.add(
        Duration(
          seconds: edge.second,
          milliseconds: edge.millisecond,
          microseconds: edge.microsecond,
        ),
      );
      final (start, end) = switch (drag.action) {
        _SavedEventAction.move => (
          target,
          target.add(event.end.difference(event.start)),
        ),
        _SavedEventAction.resizeStart => (target, event.end),
        _SavedEventAction.resizeEnd => (event.start, target),
      };
      if (end.isAfter(start)) range = DateTimeRange(start: start, end: end);
    }
    return (hit: hit, event: event, range: range);
  }

  void _clear() {
    if (_drag == null) return;
    setState(() => _drag = null);
    widget.onPreview(null);
  }

  void _finish(DragEndDetails details) {
    final proposed = _proposal(details.globalPosition)?.range;
    _clear();
    final event = widget.placement.event;
    if (proposed == null ||
        (event.start.isAtSameMomentAs(proposed.start) &&
            event.end.isAtSameMomentAs(proposed.end))) {
      return;
    }
    widget.onProposed(proposed);
  }

  @override
  void dispose() {
    if (_drag != null) {
      final notify = widget.onPreview;
      WidgetsBinding.instance.addPostFrameCallback((_) => notify(null));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints.maxHeight;
      final action = _drag?.action ?? _hover;
      final edge =
          action == _SavedEventAction.resizeStart ||
          action == _SavedEventAction.resizeEnd;
      return Listener(
        onPointerCancel: (event) {
          if (event.kind == PointerDeviceKind.mouse) _clear();
        },
        child: MouseRegion(
          cursor: edge
              ? SystemMouseCursors.resizeUpDown
              : action == _SavedEventAction.move
              ? (_drag == null
                    ? SystemMouseCursors.grab
                    : SystemMouseCursors.grabbing)
              : SystemMouseCursors.basic,
          onHover: (event) {
            final next = _actionAt(event.localPosition.dy, height);
            if (_hover != next) setState(() => _hover = next);
          },
          onExit: (_) {
            if (_hover != null) setState(() => _hover = null);
          },
          child: GestureDetector(
            excludeFromSemantics: true,
            supportedDevices: const {PointerDeviceKind.mouse},
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (details) => _start(details, height),
            onPanUpdate: (details) =>
                widget.onPreview(_proposal(details.globalPosition)),
            onPanEnd: _finish,
            onPanCancel: _clear,
            child: Stack(
              fit: StackFit.expand,
              children: [
                widget.child,
                if (edge)
                  Positioned(
                    left: 8,
                    right: 8,
                    top: action == _SavedEventAction.resizeStart ? 2 : null,
                    bottom: action == _SavedEventAction.resizeEnd ? 2 : null,
                    height: 2,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: widget.accent),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Widget _showSavedEventPreview(
  BuildContext context,
  _CalendarColors colors,
  _DayAxis axis,
  _TimelineRuler ruler,
  _SavedEventPreview? preview,
) {
  if (preview == null) return const SizedBox.shrink();
  final range = preview.range;
  final double top;
  final double height;
  final String label;
  if (range == null) {
    if (preview.hit.axis.date != axis.date) return const SizedBox.shrink();
    height = math.min(30.0, ruler.height);
    top = ruler
        .offset(preview.hit.minute)
        .clamp(0, ruler.height - height)
        .toDouble();
    label = 'Choose another time';
  } else {
    if (!range.start.isBefore(axis.end) || !range.end.isAfter(axis.date)) {
      return const SizedBox.shrink();
    }
    final start = axis.position(range.start);
    final end = axis.position(range.end);
    if (end <= ruler.minuteAtOffset(0) ||
        start >= ruler.minuteAtOffset(ruler.height)) {
      return const SizedBox.shrink();
    }
    top = math.max(0.0, ruler.offset(start));
    final bottom = ruler.offset(end);
    height = math.min(ruler.height - top, math.max(18.0, bottom - top));
    final (time, _) = _eventTime(context, preview.event.withTiming(range));
    label = '${preview.event.title} · $time';
  }
  final outline = range == null ? colors.muted : colors.accent;
  return ExcludeSemantics(
    child: Stack(
      children: [
        Positioned(
          key: ValueKey(('calendar-saved-preview', axis.date)),
          top: top,
          left: 3,
          right: 3,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                outline.withValues(alpha: .18),
                colors.surface,
              ),
              border: Border.all(color: outline),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
