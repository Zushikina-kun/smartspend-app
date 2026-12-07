// Tests for DoeService._mostRecentTuesdayReset Tuesday 06:00 PHT edge cases.
// Uses the @visibleForTesting helper mostRecentTuesdayResetForTest(nowUtc)
// so the wall clock is not needed.
//
// PHT = UTC+8.  Tuesday 06:00 PHT = Monday 22:00 UTC.

import 'package:flutter_test/flutter_test.dart';
import 'package:smartspend_app/services/doe_service.dart';

void main() {
  group('DoeService._mostRecentTuesdayReset Tuesday 06:00 PHT edge cases', () {
    // Helper: given a PHT wall time expressed as a DateTime, produce a UTC
    // DateTime suitable for passing to mostRecentTuesdayResetForTest.
    DateTime phtToUtc(int year, int month, int day, int hour, int minute) =>
        DateTime.utc(year, month, day, hour - 8, minute);

    test(
        'Tuesday before 06:00 PHT returns last week\'s Tuesday 06:00 PHT reset',
        () {
      // Choose Tuesday 2025-07-08 at 05:59 PHT (= Monday 2025-07-07 21:59 UTC)
      final nowUtc = phtToUtc(2025, 7, 8, 5, 59);
      final reset = DoeService.mostRecentTuesdayResetForTest(nowUtc);

      // Expected: Tuesday 2025-07-01 06:00 PHT = Monday 2025-06-30 22:00 UTC
      final expected = DateTime.utc(2025, 6, 30, 22, 0);
      expect(reset, equals(expected),
          reason: 'Before 06:00 on Tuesday should return the PREVIOUS '
              "Tuesday's 06:00 PHT reset");
    });

    test('Tuesday after 06:00 PHT returns today\'s Tuesday 06:00 PHT reset',
        () {
      // Choose Tuesday 2025-07-08 at 06:01 PHT (= Monday 2025-07-07 22:01 UTC)
      final nowUtc = phtToUtc(2025, 7, 8, 6, 1);
      final reset = DoeService.mostRecentTuesdayResetForTest(nowUtc);

      // Expected: Tuesday 2025-07-08 06:00 PHT = Monday 2025-07-07 22:00 UTC
      final expected = DateTime.utc(2025, 7, 7, 22, 0);
      expect(reset, equals(expected),
          reason: 'After 06:00 on Tuesday should return THIS Tuesday\'s '
              '06:00 PHT reset');
    });
  });
}
