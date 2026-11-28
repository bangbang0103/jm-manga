import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'jm_constants.dart';

class JmToken {
  final String token;
  final String tokenParam;

  const JmToken({required this.token, required this.tokenParam});
}

class JmCrypto {
  const JmCrypto._();

  static JmToken tokenAndTokenParam(
    int timestamp, {
    String version = JmConstants.appVersion,
    String secret = JmConstants.appTokenSecret,
  }) {
    return JmToken(
      token: md5Hex('$timestamp$secret'),
      tokenParam: '$timestamp,$version',
    );
  }

  static String md5Hex(String value) {
    return md5.convert(utf8.encode(value)).toString();
  }

  /// 解密域名服务器下发的加密配置。
  ///
  /// 与常规接口不同，域名服务器使用空时间戳拼接密钥，即 key = md5(secret)。
  static String decodeDomainServerData(String data) {
    final encrypted = base64.decode(data);
    final key = utf8.encode(md5Hex(JmConstants.apiDomainServerSecret));
    final decrypted = decryptAesEcb(encrypted, key);
    return utf8.decode(_stripPkcs7Padding(decrypted));
  }

  static String decodeResponseData(
    String data,
    int timestamp, {
    String secret = JmConstants.appDataSecret,
  }) {
    final encrypted = base64.decode(data);
    final key = utf8.encode(md5Hex('$timestamp$secret'));
    final decrypted = decryptAesEcb(encrypted, key);
    return utf8.decode(_stripPkcs7Padding(decrypted));
  }

  static Uint8List decryptAesEcb(List<int> encrypted, List<int> key) {
    if (encrypted.length % _Aes256.blockSize != 0) {
      throw FormatException('AES-ECB input length must be a multiple of 16');
    }
    final aes = _Aes256(key);
    final out = Uint8List(encrypted.length);
    for (
      var offset = 0;
      offset < encrypted.length;
      offset += _Aes256.blockSize
    ) {
      out.setRange(
        offset,
        offset + _Aes256.blockSize,
        aes.decryptBlock(encrypted, offset),
      );
    }
    return out;
  }

  static Uint8List _stripPkcs7Padding(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw FormatException('Missing PKCS#7 padding');
    }
    final padding = bytes.last;
    if (padding <= 0 || padding > _Aes256.blockSize || padding > bytes.length) {
      throw FormatException('Invalid PKCS#7 padding');
    }
    for (var i = bytes.length - padding; i < bytes.length; i++) {
      if (bytes[i] != padding) {
        throw FormatException('Invalid PKCS#7 padding');
      }
    }
    return Uint8List.sublistView(bytes, 0, bytes.length - padding);
  }
}

class _Aes256 {
  static const blockSize = 16;
  static const _nk = 8;
  static const _nb = 4;
  static const _nr = 14;

  final List<int> _roundKeys;

  _Aes256(List<int> key) : _roundKeys = _expandKey(key) {
    if (key.length != 32) {
      throw ArgumentError('AES-256 key must be 32 bytes');
    }
  }

  Uint8List decryptBlock(List<int> input, int offset) {
    final state = Uint8List(blockSize);
    state.setRange(0, blockSize, input, offset);

    _addRoundKey(state, _nr);
    for (var round = _nr - 1; round >= 1; round--) {
      _invShiftRows(state);
      _invSubBytes(state);
      _addRoundKey(state, round);
      _invMixColumns(state);
    }
    _invShiftRows(state);
    _invSubBytes(state);
    _addRoundKey(state, 0);

    return state;
  }

  void _addRoundKey(Uint8List state, int round) {
    final base = round * _nb;
    for (var col = 0; col < _nb; col++) {
      final word = _roundKeys[base + col];
      state[4 * col] ^= (word >> 24) & 0xff;
      state[4 * col + 1] ^= (word >> 16) & 0xff;
      state[4 * col + 2] ^= (word >> 8) & 0xff;
      state[4 * col + 3] ^= word & 0xff;
    }
  }

  static List<int> _expandKey(List<int> key) {
    if (key.length != 32) {
      throw ArgumentError('AES-256 key must be 32 bytes');
    }

    final words = List<int>.filled(_nb * (_nr + 1), 0);
    for (var i = 0; i < _nk; i++) {
      words[i] =
          (key[4 * i] << 24) |
          (key[4 * i + 1] << 16) |
          (key[4 * i + 2] << 8) |
          key[4 * i + 3];
    }

    for (var i = _nk; i < words.length; i++) {
      var temp = words[i - 1];
      if (i % _nk == 0) {
        temp = _subWord(_rotWord(temp)) ^ (_rcon[i ~/ _nk] << 24);
      } else if (i % _nk == 4) {
        temp = _subWord(temp);
      }
      words[i] = (words[i - _nk] ^ temp) & 0xffffffff;
    }

    return words;
  }

  static int _rotWord(int word) {
    return ((word << 8) | ((word >> 24) & 0xff)) & 0xffffffff;
  }

  static int _subWord(int word) {
    return (_sBox[(word >> 24) & 0xff] << 24) |
        (_sBox[(word >> 16) & 0xff] << 16) |
        (_sBox[(word >> 8) & 0xff] << 8) |
        _sBox[word & 0xff];
  }

  static void _invSubBytes(Uint8List state) {
    for (var i = 0; i < state.length; i++) {
      state[i] = _invSBox[state[i]];
    }
  }

  static void _invShiftRows(Uint8List state) {
    // Row 1: shift right by 1 (indices 1, 5, 9, 13)
    var temp = state[13];
    state[13] = state[9];
    state[9] = state[5];
    state[5] = state[1];
    state[1] = temp;

    // Row 2: swap by 2 (indices 2<->10, 6<->14)
    temp = state[2];
    state[2] = state[10];
    state[10] = temp;
    temp = state[6];
    state[6] = state[14];
    state[14] = temp;

    // Row 3: shift right by 3 == shift left by 1 (indices 3, 7, 11, 15)
    temp = state[3];
    state[3] = state[7];
    state[7] = state[11];
    state[11] = state[15];
    state[15] = temp;
  }

  static void _invMixColumns(Uint8List state) {
    for (var col = 0; col < 4; col++) {
      final i = 4 * col;
      final a0 = state[i];
      final a1 = state[i + 1];
      final a2 = state[i + 2];
      final a3 = state[i + 3];
      state[i] = _mul(14, a0) ^ _mul(11, a1) ^ _mul(13, a2) ^ _mul(9, a3);
      state[i + 1] = _mul(9, a0) ^ _mul(14, a1) ^ _mul(11, a2) ^ _mul(13, a3);
      state[i + 2] = _mul(13, a0) ^ _mul(9, a1) ^ _mul(14, a2) ^ _mul(11, a3);
      state[i + 3] = _mul(11, a0) ^ _mul(13, a1) ^ _mul(9, a2) ^ _mul(14, a3);
    }
  }

  static int _mul(int a, int b) {
    var result = 0;
    var x = b;
    var y = a;
    while (y > 0) {
      if ((y & 1) != 0) {
        result ^= x;
      }
      final highBit = x & 0x80;
      x = (x << 1) & 0xff;
      if (highBit != 0) {
        x ^= 0x1b;
      }
      y >>= 1;
    }
    return result & 0xff;
  }

  static const _rcon = <int>[
    0x00,
    0x01,
    0x02,
    0x04,
    0x08,
    0x10,
    0x20,
    0x40,
    0x80,
    0x1b,
    0x36,
  ];

  static const _sBox = <int>[
    0x63,
    0x7c,
    0x77,
    0x7b,
    0xf2,
    0x6b,
    0x6f,
    0xc5,
    0x30,
    0x01,
    0x67,
    0x2b,
    0xfe,
    0xd7,
    0xab,
    0x76,
    0xca,
    0x82,
    0xc9,
    0x7d,
    0xfa,
    0x59,
    0x47,
    0xf0,
    0xad,
    0xd4,
    0xa2,
    0xaf,
    0x9c,
    0xa4,
    0x72,
    0xc0,
    0xb7,
    0xfd,
    0x93,
    0x26,
    0x36,
    0x3f,
    0xf7,
    0xcc,
    0x34,
    0xa5,
    0xe5,
    0xf1,
    0x71,
    0xd8,
    0x31,
    0x15,
    0x04,
    0xc7,
    0x23,
    0xc3,
    0x18,
    0x96,
    0x05,
    0x9a,
    0x07,
    0x12,
    0x80,
    0xe2,
    0xeb,
    0x27,
    0xb2,
    0x75,
    0x09,
    0x83,
    0x2c,
    0x1a,
    0x1b,
    0x6e,
    0x5a,
    0xa0,
    0x52,
    0x3b,
    0xd6,
    0xb3,
    0x29,
    0xe3,
    0x2f,
    0x84,
    0x53,
    0xd1,
    0x00,
    0xed,
    0x20,
    0xfc,
    0xb1,
    0x5b,
    0x6a,
    0xcb,
    0xbe,
    0x39,
    0x4a,
    0x4c,
    0x58,
    0xcf,
    0xd0,
    0xef,
    0xaa,
    0xfb,
    0x43,
    0x4d,
    0x33,
    0x85,
    0x45,
    0xf9,
    0x02,
    0x7f,
    0x50,
    0x3c,
    0x9f,
    0xa8,
    0x51,
    0xa3,
    0x40,
    0x8f,
    0x92,
    0x9d,
    0x38,
    0xf5,
    0xbc,
    0xb6,
    0xda,
    0x21,
    0x10,
    0xff,
    0xf3,
    0xd2,
    0xcd,
    0x0c,
    0x13,
    0xec,
    0x5f,
    0x97,
    0x44,
    0x17,
    0xc4,
    0xa7,
    0x7e,
    0x3d,
    0x64,
    0x5d,
    0x19,
    0x73,
    0x60,
    0x81,
    0x4f,
    0xdc,
    0x22,
    0x2a,
    0x90,
    0x88,
    0x46,
    0xee,
    0xb8,
    0x14,
    0xde,
    0x5e,
    0x0b,
    0xdb,
    0xe0,
    0x32,
    0x3a,
    0x0a,
    0x49,
    0x06,
    0x24,
    0x5c,
    0xc2,
    0xd3,
    0xac,
    0x62,
    0x91,
    0x95,
    0xe4,
    0x79,
    0xe7,
    0xc8,
    0x37,
    0x6d,
    0x8d,
    0xd5,
    0x4e,
    0xa9,
    0x6c,
    0x56,
    0xf4,
    0xea,
    0x65,
    0x7a,
    0xae,
    0x08,
    0xba,
    0x78,
    0x25,
    0x2e,
    0x1c,
    0xa6,
    0xb4,
    0xc6,
    0xe8,
    0xdd,
    0x74,
    0x1f,
    0x4b,
    0xbd,
    0x8b,
    0x8a,
    0x70,
    0x3e,
    0xb5,
    0x66,
    0x48,
    0x03,
    0xf6,
    0x0e,
    0x61,
    0x35,
    0x57,
    0xb9,
    0x86,
    0xc1,
    0x1d,
    0x9e,
    0xe1,
    0xf8,
    0x98,
    0x11,
    0x69,
    0xd9,
    0x8e,
    0x94,
    0x9b,
    0x1e,
    0x87,
    0xe9,
    0xce,
    0x55,
    0x28,
    0xdf,
    0x8c,
    0xa1,
    0x89,
    0x0d,
    0xbf,
    0xe6,
    0x42,
    0x68,
    0x41,
    0x99,
    0x2d,
    0x0f,
    0xb0,
    0x54,
    0xbb,
    0x16,
  ];

  static const _invSBox = <int>[
    0x52,
    0x09,
    0x6a,
    0xd5,
    0x30,
    0x36,
    0xa5,
    0x38,
    0xbf,
    0x40,
    0xa3,
    0x9e,
    0x81,
    0xf3,
    0xd7,
    0xfb,
    0x7c,
    0xe3,
    0x39,
    0x82,
    0x9b,
    0x2f,
    0xff,
    0x87,
    0x34,
    0x8e,
    0x43,
    0x44,
    0xc4,
    0xde,
    0xe9,
    0xcb,
    0x54,
    0x7b,
    0x94,
    0x32,
    0xa6,
    0xc2,
    0x23,
    0x3d,
    0xee,
    0x4c,
    0x95,
    0x0b,
    0x42,
    0xfa,
    0xc3,
    0x4e,
    0x08,
    0x2e,
    0xa1,
    0x66,
    0x28,
    0xd9,
    0x24,
    0xb2,
    0x76,
    0x5b,
    0xa2,
    0x49,
    0x6d,
    0x8b,
    0xd1,
    0x25,
    0x72,
    0xf8,
    0xf6,
    0x64,
    0x86,
    0x68,
    0x98,
    0x16,
    0xd4,
    0xa4,
    0x5c,
    0xcc,
    0x5d,
    0x65,
    0xb6,
    0x92,
    0x6c,
    0x70,
    0x48,
    0x50,
    0xfd,
    0xed,
    0xb9,
    0xda,
    0x5e,
    0x15,
    0x46,
    0x57,
    0xa7,
    0x8d,
    0x9d,
    0x84,
    0x90,
    0xd8,
    0xab,
    0x00,
    0x8c,
    0xbc,
    0xd3,
    0x0a,
    0xf7,
    0xe4,
    0x58,
    0x05,
    0xb8,
    0xb3,
    0x45,
    0x06,
    0xd0,
    0x2c,
    0x1e,
    0x8f,
    0xca,
    0x3f,
    0x0f,
    0x02,
    0xc1,
    0xaf,
    0xbd,
    0x03,
    0x01,
    0x13,
    0x8a,
    0x6b,
    0x3a,
    0x91,
    0x11,
    0x41,
    0x4f,
    0x67,
    0xdc,
    0xea,
    0x97,
    0xf2,
    0xcf,
    0xce,
    0xf0,
    0xb4,
    0xe6,
    0x73,
    0x96,
    0xac,
    0x74,
    0x22,
    0xe7,
    0xad,
    0x35,
    0x85,
    0xe2,
    0xf9,
    0x37,
    0xe8,
    0x1c,
    0x75,
    0xdf,
    0x6e,
    0x47,
    0xf1,
    0x1a,
    0x71,
    0x1d,
    0x29,
    0xc5,
    0x89,
    0x6f,
    0xb7,
    0x62,
    0x0e,
    0xaa,
    0x18,
    0xbe,
    0x1b,
    0xfc,
    0x56,
    0x3e,
    0x4b,
    0xc6,
    0xd2,
    0x79,
    0x20,
    0x9a,
    0xdb,
    0xc0,
    0xfe,
    0x78,
    0xcd,
    0x5a,
    0xf4,
    0x1f,
    0xdd,
    0xa8,
    0x33,
    0x88,
    0x07,
    0xc7,
    0x31,
    0xb1,
    0x12,
    0x10,
    0x59,
    0x27,
    0x80,
    0xec,
    0x5f,
    0x60,
    0x51,
    0x7f,
    0xa9,
    0x19,
    0xb5,
    0x4a,
    0x0d,
    0x2d,
    0xe5,
    0x7a,
    0x9f,
    0x93,
    0xc9,
    0x9c,
    0xef,
    0xa0,
    0xe0,
    0x3b,
    0x4d,
    0xae,
    0x2a,
    0xf5,
    0xb0,
    0xc8,
    0xeb,
    0xbb,
    0x3c,
    0x83,
    0x53,
    0x99,
    0x61,
    0x17,
    0x2b,
    0x04,
    0x7e,
    0xba,
    0x77,
    0xd6,
    0x26,
    0xe1,
    0x69,
    0x14,
    0x63,
    0x55,
    0x21,
    0x0c,
    0x7d,
  ];
}
