import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Wraps one key under another so the same key can be unlocked by more than
/// one secret - a password today, a recovery code as well.
///
/// The wrap is a one-time-pad XOR against KDF output, then an HMAC over the
/// result (encrypt-then-MAC). That holds because each 64-byte block of
/// wrapping material is used for exactly one key: it comes from a KDF over a
/// salt that belongs to this one account and this one wrapping secret, so the
/// pad is never reused. The MAC is what turns a wrong secret into a clean
/// "no" instead of 32 bytes of garbage handed to the cipher.
abstract final class KeyWrap {
  /// Wrapping material is split in half: the first 32 bytes are the pad, the
  /// rest is the MAC key. One KDF call produces both, and neither half is
  /// ever used for the other job.
  static const int materialLengthBytes = 64;

  static const int _macLengthBytes = 32;

  static final Random _secureRandom = Random.secure();

  /// A fresh 256-bit key for [HiveAesCipher] to encrypt the boxes with.
  static Uint8List newMasterKey() {
    final key = Uint8List(32);
    for (var i = 0; i < key.length; i++) {
      key[i] = _secureRandom.nextInt(256);
    }
    return key;
  }

  /// Returns `key` XOR-ed with the pad, followed by the MAC over that.
  static Uint8List wrap(Uint8List key, Uint8List material) {
    _checkMaterial(material);
    final pad = Uint8List.sublistView(material, 0, 32);
    final macKey = Uint8List.sublistView(material, 32);

    final sealed = Uint8List(key.length);
    for (var i = 0; i < key.length; i++) {
      sealed[i] = key[i] ^ pad[i % pad.length];
    }
    final mac = Hmac(sha256, macKey).convert(sealed).bytes;

    return Uint8List(sealed.length + mac.length)
      ..setRange(0, sealed.length, sealed)
      ..setRange(sealed.length, sealed.length + mac.length, mac);
  }

  /// Reverses [wrap]. Returns null when the MAC doesn't check out - a wrong
  /// password or recovery code, or a record someone edited underneath us.
  static Uint8List? unwrap(Uint8List blob, Uint8List material) {
    _checkMaterial(material);
    if (blob.length <= _macLengthBytes) return null;

    final pad = Uint8List.sublistView(material, 0, 32);
    final macKey = Uint8List.sublistView(material, 32);
    final sealed = Uint8List.sublistView(blob, 0, blob.length - _macLengthBytes);
    final mac = Uint8List.sublistView(blob, blob.length - _macLengthBytes);

    final expected = Hmac(sha256, macKey).convert(sealed).bytes;
    if (!_constantTimeEquals(expected, mac)) return null;

    final key = Uint8List(sealed.length);
    for (var i = 0; i < sealed.length; i++) {
      key[i] = sealed[i] ^ pad[i % pad.length];
    }
    return key;
  }

  static void _checkMaterial(Uint8List material) {
    if (material.length != materialLengthBytes) {
      throw ArgumentError.value(
        material.length,
        'material.length',
        'wrapping material must be exactly $materialLengthBytes bytes',
      );
    }
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    var diff = a.length ^ b.length;
    final shared = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < shared; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
