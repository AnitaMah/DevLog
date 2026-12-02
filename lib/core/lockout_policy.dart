/// How long an account is blocked from further login attempts after a run of
/// failures, and when it tips over into a full lockout.
///
/// One mechanism covers both: every failure writes a `lockedUntil` the next
/// attempt has to wait out, and the wait grows with the count. That means the
/// backoff survives an app restart - a local attacker who kills the process
/// between guesses gains nothing, which an in-memory delay would not give.
class LockoutPolicy {
  const LockoutPolicy({
    this.freeAttempts = 3,
    this.firstDelay = const Duration(seconds: 1),
    this.maxDelay = const Duration(minutes: 5),
    this.lockAfterAttempts = 10,
    this.lockDuration = const Duration(minutes: 30),
  })  : assert(freeAttempts >= 0),
        assert(lockAfterAttempts > freeAttempts);

  /// Failures that cost nothing. A mistyped password is the common case; the
  /// first few attempts shouldn't feel like a punishment.
  final int freeAttempts;

  /// The wait after the first non-free failure. Doubles from there.
  final Duration firstDelay;

  /// Ceiling on the doubling, so the wait before the lockout stays bounded.
  final Duration maxDelay;

  /// Failure count at which the account locks for [lockDuration].
  final int lockAfterAttempts;

  final Duration lockDuration;

  /// True once [failedAttempts] has reached the lockout threshold, as opposed
  /// to merely being throttled.
  bool isLockedOut(int failedAttempts) => failedAttempts >= lockAfterAttempts;

  /// How long the next attempt has to wait, given the failures so far.
  Duration delayAfter(int failedAttempts) {
    if (failedAttempts >= lockAfterAttempts) return lockDuration;
    final chargeable = failedAttempts - freeAttempts;
    if (chargeable <= 0) return Duration.zero;

    final doubled = firstDelay * (1 << (chargeable - 1));
    return doubled > maxDelay ? maxDelay : doubled;
  }

  /// When the next attempt becomes allowed, or null when it is allowed now.
  DateTime? blockedUntil(int failedAttempts, DateTime now) {
    final delay = delayAfter(failedAttempts);
    return delay == Duration.zero ? null : now.add(delay);
  }
}
