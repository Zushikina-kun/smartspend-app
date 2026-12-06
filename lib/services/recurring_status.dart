/// Shared helpers for interpreting the `paused_until` column on recurring
/// items. Previously this logic was copy-pasted across bill_calendar_screen,
/// forecast_service, home_screen and recurring_screen.
library;

/// Sentinel date stored in `paused_until` for indefinitely paused items.
const String kIndefinitePauseDate = '9999-12-31';

/// Whether [pausedUntil] holds the indefinite-pause sentinel.
bool isIndefinitelyPaused(String? pausedUntil) =>
    pausedUntil == kIndefinitePauseDate;

/// Whether a recurring item with this `paused_until` value is currently
/// paused: the indefinite sentinel, or a date still in the future.
bool isRecurringPaused(String? pausedUntil, {DateTime? now}) {
  if (pausedUntil == null) return false;
  if (isIndefinitelyPaused(pausedUntil)) return true;
  final until = DateTime.tryParse(pausedUntil);
  return until != null && until.isAfter(now ?? DateTime.now());
}
