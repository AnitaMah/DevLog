// Unit tests for the registration/reset password policy (step 34).
//
// Pure and synchronous - no Hive, no KDF, no widgets.

import 'package:flutter_test/flutter_test.dart';

import 'package:dev_log/core/password_policy.dart';

void main() {
  PasswordAssessment check(String password, {String? username}) =>
      PasswordPolicy.evaluate(password, username: username);

  group('hard rules', () {
    test('an empty or blank password is refused, and reads as blank', () {
      expect(check('').issues, [PasswordIssue.blank]);
      expect(check('    ').issues, [PasswordIssue.blank]);
      expect(check('').acceptable, isFalse);
    });

    test('11 characters is too short and 12 is not', () {
      expect(check('Shortish1!x').issues, contains(PasswordIssue.tooShort));
      expect(check('Shortish1!xy').acceptable, isTrue);
    });

    test('a password past the length cap is refused', () {
      expect(
        check('Vn7${'q' * 200}').issues,
        contains(PasswordIssue.tooLong),
      );
    });

    test('common passwords are caught through their usual decoration', () {
      for (final password in [
        'password',
        'Password123!',
        'qwertyuiop',
        'iloveyou',
        'letmein99',
        'correcthorsebatterystaple',
      ]) {
        expect(
          check(password).issues,
          contains(PasswordIssue.common),
          reason: '$password should be rejected as a common password',
        );
      }
    });

    test('keyboard and alphabet runs are caught in either direction', () {
      expect(check('Xk-abcdefTT9').issues, contains(PasswordIssue.sequence));
      expect(check('Xk-98765TTq9').issues, contains(PasswordIssue.sequence));
      expect(check('Xk-asdfgTTq9').issues, contains(PasswordIssue.sequence));
      // Four characters of a run is not a run.
      expect(check('Xk-abcdTTq9z').issues, isEmpty);
    });

    test('length made of too few characters is refused', () {
      expect(check('aaaaaaaaaaaa').issues, contains(PasswordIssue.repetitive));
      expect(check('ababababab12').issues, contains(PasswordIssue.repetitive));
      // Four distinct characters, however arranged.
      expect(check('ab12ba21ba12').issues, contains(PasswordIssue.repetitive));
    });

    test('the username cannot be hidden in the password', () {
      expect(
        check('Grace-hopper-1906', username: 'grace').issues,
        contains(PasswordIssue.containsUsername),
      );
      // Case and surrounding space don't help.
      expect(
        check('xxGRACExx-1906', username: '  Grace ').issues,
        contains(PasswordIssue.containsUsername),
      );
      // A username under three characters is too short to be a useful check.
      expect(check('ad-Vn7qpz!2Kf', username: 'ad').issues, isEmpty);
    });
  });

  group('strength', () {
    test('a password that breaks a rule is never graded above weak', () {
      // Long and varied, but it contains an alphabet run.
      final assessment = check(r'Qf!9abcdefgh#Zx2Vm$7Lp');
      expect(assessment.issues, isNotEmpty);
      expect(assessment.strength, PasswordStrength.weak);
    });

    test('grades climb with length and character variety', () {
      expect(check('lowercaseonlyx').strength, PasswordStrength.fair);
      expect(check('Mixed-Case-9x').strength, PasswordStrength.good);
      expect(
        check(r'Vn7q!Zp2Kf#Lm9Tx$Rb4').strength,
        PasswordStrength.strong,
      );
    });

    test('repeats are worth less than fresh characters', () {
      final padded = check('Vn7q!Zp2Kfxxxxxxxxxx');
      final fresh = check(r'Vn7q!Zp2Kf#Lm9Tx$Rb4');
      expect(padded.estimatedBits, lessThan(fresh.estimatedBits));
      // Padding out a 10-character password to 14 doesn't earn the grade that
      // 14 fresh characters would.
      expect(check('Vn7q!Zp2Kfxxxx').strength, PasswordStrength.good);
      expect(check(r'Vn7q!Zp2Kf#Lm9').strength, PasswordStrength.strong);
    });

    test('an empty password has no entropy', () {
      expect(check('').estimatedBits, 0);
    });
  });

  test('every issue has a message', () {
    for (final issue in PasswordIssue.values) {
      expect(PasswordPolicy.messageFor(issue), isNotEmpty);
    }
    for (final strength in PasswordStrength.values) {
      expect(PasswordPolicy.labelFor(strength), isNotEmpty);
    }
  });
}
