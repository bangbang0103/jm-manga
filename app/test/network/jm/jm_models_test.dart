import 'package:jm_manga/network/jm/jm_models.dart';
import 'package:test/test.dart';

void main() {
  group('JmChapter.fromJson', () {
    test('maps series_id to albumId for multi-chapter album', () {
      final chapter = JmChapter.fromJson({
        'id': 123,
        'series_id': '456',
        'name': 'Chapter 1',
        'images': ['00001.webp', '00002.webp'],
      });

      expect(chapter.id, '123');
      expect(chapter.albumId, '456');
      expect(chapter.title, 'Chapter 1');
      expect(chapter.imageNames, ['00001.webp', '00002.webp']);
    });

    test('falls back to chapter id for single album (series_id = 0)', () {
      final chapter = JmChapter.fromJson({
        'id': 386957,
        'series_id': '0',
        'name': 'Single Album',
        'images': ['00001.webp'],
      });

      expect(chapter.id, '386957');
      expect(chapter.albumId, '386957');
    });

    test('falls back to chapter id when series_id is missing', () {
      final chapter = JmChapter.fromJson({
        'id': 789,
        'name': 'No Series',
        'images': [],
      });

      expect(chapter.id, '789');
      expect(chapter.albumId, '789');
    });
  });

  group('JmChapter.fromComicReadJson', () {
    test('parses sorted images, file names, and scramble_id', () {
      final chapter = JmChapter.fromComicReadJson({
        'id': 12345,
        'series_id': '678',
        'name': 'Chapter 2',
        'scramble_id': '220980',
        'images': [
          {
            'page': 2,
            'image':
                'https://cdn-msp.example.com/media/photos/12345/00002.webp?v=123',
          },
          {
            'page': 1,
            'image':
                'https://cdn-msp.example.com/media/photos/12345/00001.webp?v=123',
          },
        ],
      });

      expect(chapter.id, '12345');
      expect(chapter.albumId, '678');
      expect(chapter.title, 'Chapter 2');
      expect(chapter.scrambleId, 220980);
      expect(chapter.imageNames, ['00001.webp', '00002.webp']);
    });
  });

  group('JmLoginResult.fromJson', () {
    test('parses jwttoken when present', () {
      final result = JmLoginResult.fromJson({
        'uid': 42,
        'username': 'alice',
        's': 'avs-session',
        'jwttoken': 'jwt.token.value',
        'album_favorites': 3,
        'album_favorites_max': 100,
      });

      expect(result.uid, '42');
      expect(result.session, 'avs-session');
      expect(result.jwtToken, 'jwt.token.value');
    });
  });

  group('JmComment.fromJson', () {
    Map<String, dynamic> baseJson() => {
          'CID': '11005404',
          'UID': '708492',
          'username': 'tester',
          'content': '<div>content</div>',
          'likes': '0',
          'addtime': 'Sep 01, 2026',
          'photo': 'nopic-Male.gif',
        };

    test('marks comment as spoiler when spoiler is 2', () {
      final comment = JmComment.fromJson({...baseJson(), 'spoiler': '2'});
      expect(comment.isSpoiler, isTrue);
    });

    test('treats spoiler 1 or missing as non-spoiler', () {
      expect(
        JmComment.fromJson({...baseJson(), 'spoiler': '1'}).isSpoiler,
        isFalse,
      );
      expect(JmComment.fromJson(baseJson()).isSpoiler, isFalse);
    });

    test('parses nested replies with their own spoiler flags', () {
      final comment = JmComment.fromJson({
        ...baseJson(),
        'replys': [
          {'CID': '1', 'UID': '2', 'username': 'a', 'spoiler': '2'},
          {'CID': '3', 'UID': '4', 'username': 'b', 'spoiler': '1'},
        ],
      });

      expect(comment.replies, hasLength(2));
      expect(comment.replies.first.isSpoiler, isTrue);
      expect(comment.replies.last.isSpoiler, isFalse);
    });
  });
}
