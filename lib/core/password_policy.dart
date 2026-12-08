import 'dart:math' as math;

import 'common_passwords.dart';

/// How strong a password looks, for the meter on the registration and reset
/// forms. Only a presentation grade - what is *allowed* is
/// [PasswordAssessment.acceptable], which is about [PasswordAssessment.issues]
/// and not about this.
enum PasswordStrength { weak, fair, good, strong }

/// A hard rule the password breaks. Anything listed here blocks submission;
/// there is deliberately no "weak but allowed anyway" path, since the password
/// is the only thing standing between a stolen laptop and the notes.
enum PasswordIssue {
  /// Shorter than [PasswordPolicy.minLength].
  tooShort,

  /// Longer than [PasswordPolicy.maxLength]. Not a security rule - a bound so
  /// a pasted file can't be handed to the KDF.
  tooLong,

  /// In the bundled common-password list, or one of those with the usual
  /// decoration stripped ("Password123!").
  common,

  /// Contains an obvious keyboard or alphabet run ("qwerty", "123456").
  sequence,

  /// Built from too few distinct characters to be worth its length
  /// ("aaaaaaaaaaaa", "abababababab").
  repetitive,

  /// Contains the username, or is contained by it.
  containsUsername,

  /// Only whitespace, or whitespace around nothing.
  blank,
}

/// The verdict on one candidate password: what's wrong with it, and - if
/// nothing is - how strong it looks.
class PasswordAssessment {
  const PasswordAssessment({
    required this.issues,
    required this.strength,
    required this.estimatedBits,
  });

  /// Every rule the password breaks, in the order [PasswordPolicy] checks
  /// them, so the first entry is the one worth showing.
  final List<PasswordIssue> issues;

  final PasswordStrength strength;

  /// The rough entropy the meter is derived from. Exposed for the meter's fill
  /// fraction and for tests; not shown to the user, who is not helped by a
  /// number that pretends to more precision than it has.
  final double estimatedBits;

  /// True when the password breaks no hard rule. An empty password is *not*
  /// acceptable, so a form can gate its submit button on this alone.
  bool get acceptable => issues.isEmpty;
}

/// The password rules for registration, recovery-code reset and password
/// change: a 12-character floor, a common-password check, and the strength
/// estimate behind the meter.
///
/// Pure and synchronous, so the screens can re-run it on every keystroke
/// without touching the KDF. It deliberately lives outside [AuthService]:
/// that class verifies and wraps keys, and its own tests use short throwaway
/// passwords that this would reject.
class PasswordPolicy {
  PasswordPolicy._();

  /// 12 rather than 8: the hash is PBKDF2 at 310k iterations, which buys
  /// maybe four orders of magnitude against an offline attack on the Hive
  /// file - length is what actually carries the rest.
  static const int minLength = 12;

  /// Not a strength rule - see [PasswordIssue.tooLong].
  static const int maxLength = 128;

  /// Runs every rule over [password].
  ///
  /// [username] is checked against when given, so "ada" can't register with
  /// "adaadaadaada".
  static PasswordAssessment evaluate(String password, {String? username}) {
    final issues = <PasswordIssue>[];

    if (password.trim().isEmpty) {
      issues.add(PasswordIssue.blank);
    } else {
      if (password.length < minLength) issues.add(PasswordIssue.tooShort);
      if (password.length > maxLength) issues.add(PasswordIssue.tooLong);
      if (_isCommon(password)) issues.add(PasswordIssue.common);
      if (_hasSequence(password)) issues.add(PasswordIssue.sequence);
      if (_isRepetitive(password)) issues.add(PasswordIssue.repetitive);
      if (_collidesWithUsername(password, username)) {
        issues.add(PasswordIssue.containsUsername);
      }
    }

    final bits = estimateBits(password);
    return PasswordAssessment(
      issues: issues,
      // A password that breaks a rule is shown as weak whatever its length:
      // "strong" next to a refusal would read as a contradiction.
      strength: issues.isEmpty ? _grade(bits) : PasswordStrength.weak,
      estimatedBits: bits,
    );
  }

  /// A rough entropy estimate in bits: the size of the character pool the
  /// password draws on, spread over its length, with repeated characters
  /// counted at half - they cost an attacker who guesses by pattern much less
  /// than fresh ones.
  ///
  /// It is an estimate, not a measurement. It can't see that "correcthorse" is
  /// two dictionary words; the common-password and sequence checks above are
  /// what cover the guessable cases.
  static double estimateBits(String password) {
    if (password.isEmpty) return 0;

    var pool = 0;
    if (password.contains(RegExp(r'[a-z]'))) pool += 26;
    if (password.contains(RegExp(r'[A-Z]'))) pool += 26;
    if (password.contains(RegExp(r'[0-9]'))) pool += 10;
    if (password.contains(RegExp(r'[^a-zA-Z0-9]'))) pool += 33;

    final distinct = password.split('').toSet().length;
    final effectiveLength = distinct + (password.length - distinct) * 0.5;
    return effectiveLength * (math.log(pool) / math.ln2);
  }

  static PasswordStrength _grade(double bits) {
    if (bits < 45) return PasswordStrength.weak;
    if (bits < 65) return PasswordStrength.fair;
    if (bits < 85) return PasswordStrength.good;
    return PasswordStrength.strong;
  }

  /// Checks the list both as typed and with the decoration people add to get
  /// past a rules box: capitalised first letter, trailing digits, trailing
  /// punctuation. "Password123!" and "password" are the same password.
  static bool _isCommon(String password) {
    final lower = password.toLowerCase();
    if (kCommonPasswords.contains(lower)) return true;

    final stripped = lower.replaceAll(RegExp(r'[0-9!@#$%^&*._\-]+$'), '');
    return stripped.length >= 3 && kCommonPasswords.contains(stripped);
  }

  /// Any run of 5+ characters that walks a keyboard row or the alphabet, in
  /// either direction. Five, so a stray "abcde" inside a long passphrase is
  /// caught but a two-letter overlap isn't.
  static bool _hasSequence(String password) {
    const runs = [
      'abcdefghijklmnopqrstuvwxyz',
      '01234567890',
      'qwertyuiop',
      'asdfghjkl',
      'zxcvbnm',
    ];
    final lower = password.toLowerCase();
    for (final run in runs) {
      final reversed = run.split('').reversed.join();
      for (var i = 0; i + 5 <= run.length; i++) {
        if (lower.contains(run.substring(i, i + 5))) return true;
      }
      for (var i = 0; i + 5 <= reversed.length; i++) {
        if (lower.contains(reversed.substring(i, i + 5))) return true;
      }
    }
    return false;
  }

  /// Fewer than 5 distinct characters, or a short unit repeated to length -
  /// both ways of hitting 12 characters without adding anything to guess.
  static bool _isRepetitive(String password) {
    if (password.split('').toSet().length < 5) return true;

    for (var unit = 1; unit <= password.length ~/ 3; unit++) {
      if (password.length % unit != 0) continue;
      final head = password.substring(0, unit);
      if (List.generate(password.length ~/ unit, (_) => head).join() ==
          password) {
        return true;
      }
    }
    return false;
  }

  static bool _collidesWithUsername(String password, String? username) {
    final name = username?.trim().toLowerCase() ?? '';
    if (name.length < 3) return false;
    final lower = password.toLowerCase();
    return lower.contains(name) || name.contains(lower);
  }

  /// What to put on screen for an issue. One line each, naming the fix rather
  /// than the rule.
  static String messageFor(PasswordIssue issue) {
    switch (issue) {
      case PasswordIssue.blank:
        return "Enter a password.";
      case PasswordIssue.tooShort:
        return "Use at least $minLength characters - length is what makes this "
            "password hard to break.";
      case PasswordIssue.tooLong:
        return "Keep it under $maxLength characters.";
      case PasswordIssue.common:
        return "That is one of the most commonly used passwords. Pick "
            "something no list would have.";
      case PasswordIssue.sequence:
        return "That contains a keyboard or alphabet run. Break the pattern.";
      case PasswordIssue.repetitive:
        return "That is the same few characters repeated - it is as weak as "
            "its shortest unit.";
      case PasswordIssue.containsUsername:
        return "Leave your username out of your password.";
    }
  }

  /// The meter's label.
  static String labelFor(PasswordStrength strength) {
    switch (strength) {
      case PasswordStrength.weak:
        return "Weak";
      case PasswordStrength.fair:
        return "Fair";
      case PasswordStrength.good:
        return "Good";
      case PasswordStrength.strong:
        return "Strong";
    }
  }
}
