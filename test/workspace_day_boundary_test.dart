import 'package:easy/workspace_day_boundary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('refreshes at local midnight and when returning after a pause', (
    tester,
  ) async {
    final origin = tester.binding.clock.now();
    final beforeMidnight = DateTime(2026, 11, 30, 23, 59, 58);
    var changes = 0;
    final boundary = WorkspaceDayBoundary(
      now: () =>
          beforeMidnight.add(tester.binding.clock.now().difference(origin)),
      onDateChanged: () => changes++,
    );
    try {
      boundary.start();
      boundary.start();
      await tester.pump(const Duration(seconds: 1));
      expect(changes, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(changes, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(changes, 1);

      boundary.pause();
      await tester.pump(const Duration(days: 3));
      expect(changes, 1);
      boundary.start();
      expect(changes, 2);
      boundary.start();
      expect(changes, 2);
    } finally {
      boundary.pause();
    }
  });
}
