import 'dart:math';

final Random _random = Random.secure();

/// Generates a random RFC 4122 version 4 UUID, e.g.
/// `f47ac10b-58cc-4372-a567-0e02b2c3d479` - 122 bits of randomness, which
/// makes a collision between two calls astronomically unlikely even across
/// processes/devices, unlike the old counter-based scheme this replaces.
///
/// Existing records already carrying the old `<millis>-<counter>` ids keep
/// working: nothing anywhere parses an id's shape, so the two formats are
/// just different opaque strings to every lookup that compares by equality.
String generateId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));

  // Version 4: the 4 high bits of byte 6 are fixed to 0100.
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  // Variant 1 (RFC 4122): the 2 high bits of byte 8 are fixed to 10.
  bytes[8] = (bytes[8] & 0x3F) | 0x80;

  String hex(int start, int end) =>
      bytes.sublist(start, end).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
