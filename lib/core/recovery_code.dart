import 'dart:math';

/// The one-time code handed out at registration, the only other way into an
/// account's data if the password is lost.
///
/// 160 bits of entropy in Crockford's base32, grouped for transcription:
/// `A1B2C-3D4E5-...`. The alphabet leaves out I, L, O and U, and [normalize]
/// folds the look-alikes back, so a code copied off a screen by hand still
/// works.
abstract final class RecoveryCode {
  static const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  static const int _groups = 8;
  static const int _groupLength = 4;

  static final Random _secureRandom = Random.secure();

  /// A fresh code, formatted for display. 32 characters over a 32-symbol
  /// alphabet: 160 bits, well past guessing range.
  static String generate() {
    final groups = <String>[];
    for (var g = 0; g < _groups; g++) {
      final chars = List.generate(
        _groupLength,
        (_) => _alphabet[_secureRandom.nextInt(_alphabet.length)],
      );
      groups.add(chars.join());
    }
    return groups.join('-');
  }

  /// Folds a typed-in code back to what [generate] produced: upper case, no
  /// separators, and the characters people substitute for each other mapped
  /// home (O to 0, I/L to 1).
  static String normalize(String input) {
    final buffer = StringBuffer();
    for (final char in input.toUpperCase().split('')) {
      switch (char) {
        case 'O':
          buffer.write('0');
        case 'I':
        case 'L':
          buffer.write('1');
        case 'U': // not in the alphabet; only ever a misread V
          buffer.write('V');
        default:
          if (_alphabet.contains(char)) buffer.write(char);
      }
    }
    return buffer.toString();
  }

  /// True when [input] has the shape of a code at all. Checked before the KDF
  /// so a stray paste doesn't cost a second of hashing.
  static bool looksValid(String input) =>
      normalize(input).length == _groups * _groupLength;
}
