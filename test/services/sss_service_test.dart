// Tests for SSSService bracket lookup.
// Pure logic tests — no DB, no network, no SharedPreferences.

import 'package:flutter_test/flutter_test.dart';
import 'package:smartspend_app/services/egov/sss_service.dart';

void main() {
  group('SSSService.calculateMonthlyContribution — bracket lookup', () {
    test(
        'salary below the ₱4,000 MSC floor returns the same contribution as ₱4,000',
        () {
      final belowFloor = SSSService.calculateMonthlyContribution(3500);
      final atFloor = SSSService.calculateMonthlyContribution(4000);
      // The floor guard clamps 3,500 → 4,000, so both should return identical
      // contribution amounts.
      expect(belowFloor['totalContribution'],
          equals(atFloor['totalContribution']));
      expect(belowFloor['employeeShare'], equals(atFloor['employeeShare']));
      expect(belowFloor['employerShare'], equals(atFloor['employerShare']));
    });

    test(
        'salary of ₱29,750 returns the ceiling bracket contribution, not the penultimate bracket',
        () {
      // The penultimate bracket covers ₱24,750–₱29,749 with totalContribution 4095.
      // The ceiling bracket covers ₱29,750–₱30,000 with totalContribution 4200.
      final result = SSSService.calculateMonthlyContribution(29750);
      expect(result['totalContribution'], equals(4200.0));
      expect(result['employeeShare'], equals(1350.0));
      expect(result['employerShare'], equals(2850.0));
    });
  });
}
