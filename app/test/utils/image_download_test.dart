import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/utils/image_download.dart';

void main() {
  group('image_download helpers', () {
    test('sanitizeImageBaseName strips path traversal and unsafe chars', () {
      expect(sanitizeImageBaseName('../../evil name?.jpg'), 'evil_name_');
      expect(sanitizeImageBaseName('..'), 'image');
      expect(sanitizeImageBaseName('.'), 'image');
      expect(sanitizeImageBaseName('00001.webp'), '00001');
    });

    test('extensionForImageBytes detects magic headers before fallback', () {
      expect(
        extensionForImageBytes(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]), 'a.png'),
        '.jpg',
      );
      expect(
        extensionForImageBytes(
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
          'a.jpg',
        ),
        '.png',
      );
      expect(
        extensionForImageBytes(
          Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
          'a.jpg',
        ),
        '.gif',
      );
      expect(
        extensionForImageBytes(
          Uint8List.fromList([
            0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
          ]),
          'a.jpg',
        ),
        '.webp',
      );
      expect(
        extensionForImageBytes(Uint8List.fromList([1, 2, 3]), 'photo.webp'),
        '.webp',
      );
      expect(
        extensionForImageBytes(Uint8List.fromList([1, 2, 3]), 'photo.unknown'),
        '.jpg',
      );
    });
  });
}
