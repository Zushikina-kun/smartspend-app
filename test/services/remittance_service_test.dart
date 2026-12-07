// Tests for RemittanceService.getPhpPerUnit.
// Pure logic tests — no DB, no network.
// SharedPreferences is backed by in-memory mock values via setMockInitialValues.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartspend_app/services/remittance_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RemittanceService.getPhpPerUnit', () {
    test('returns cached PHP-per-unit when a valid rate is stored', () async {
      // Store a cached rate: 1 PHP buys 0.0177 USD  →  PHP per 1 USD = ~56.5
      SharedPreferences.setMockInitialValues({
        'exchange_rate_USD': '0.01770', // foreign per 1 PHP
      });
      final result = await RemittanceService.getPhpPerUnit('USD');
      // 1 / 0.0177 ≈ 56.497…
      expect(result, closeTo(1.0 / 0.01770, 0.001));
    });

    test('falls back to _fallbackRates when no cached rate exists', () async {
      SharedPreferences.setMockInitialValues({}); // no cached rates
      final result = await RemittanceService.getPhpPerUnit('USD');
      // Fallback for USD is 56.0
      expect(result, 56.0);
    });

    test('returns 1.0 for an unknown currency not in cache or fallback',
        () async {
      SharedPreferences.setMockInitialValues({});
      // 'XYZ' is not in _fallbackRates; the method returns 1.0 as the default
      final result = await RemittanceService.getPhpPerUnit('XYZ');
      expect(result, 1.0);
    });
  });
}
