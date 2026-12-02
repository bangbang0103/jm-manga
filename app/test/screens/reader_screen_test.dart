import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/models/album.dart';
import 'package:jm_manga/models/reader_initial_data.dart';
import 'package:jm_manga/models/reading_progress.dart';
import 'package:jm_manga/providers/repository_provider.dart';
import 'package:jm_manga/screens/reader_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_repository.dart';
import '../pending_image_provider.dart';
import '../testable_app.dart';

class _ReaderFakeRepo extends FakeApiRepository {
  _ReaderFakeRepo(this.photo);

  final PhotoDetail photo;
  final List<ReadingProgress> synced = [];
  final List<String> requestedImageUrls = [];

  @override
  Future<PhotoDetail> getPhotoDetail(String photoId) async => photo;

  @override
  ImageProvider imageProvider(String url) {
    requestedImageUrls.add(url);
    return const PendingImageProvider();
  }

  @override
  Future<void> syncProgress(ReadingProgress progress) async {
    synced.add(progress);
  }
}

PhotoDetail _photo({required int pageCount}) {
  return PhotoDetail(
    photoId: 'p1',
    title: 'Chapter 1',
    albumId: '1',
    pageCount: pageCount,
    imageUrls: [
      for (var i = 0; i < pageCount; i++) 'https://example.com/p1_$i.jpg',
    ],
  );
}

AlbumDetail _album() {
  return AlbumDetail(
    albumId: '1',
    title: 'Album One',
    description: '',
    author: '',
    tags: const [],
    episodes: const [
      {'photo_id': 'p1', 'title': 'Chapter 1', 'index': 1},
    ],
  );
}

ReadingProgress _progress(int imageIndex) {
  return ReadingProgress(
    albumId: '1',
    photoId: 'p1',
    title: 'Chapter 1',
    imageIndex: imageIndex,
    isFinished: false,
    lastReadAt: '2026-01-01T00:00:00Z',
  );
}

void main() {
  group('ReaderScreen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('starts at the first page without saved progress', (
      WidgetTester tester,
    ) async {
      final repo = _ReaderFakeRepo(_photo(pageCount: 20));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: const [],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);

      expect(find.text('Page 1 / 20'), findsOneWidget);
    });

    testWidgets('resumes to the saved page and syncs that position', (
      WidgetTester tester,
    ) async {
      final repo = _ReaderFakeRepo(_photo(pageCount: 20));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: [_progress(5)],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);

      expect(find.text('Page 6 / 20'), findsOneWidget);
      expect(repo.synced, isNotEmpty);
      expect(repo.synced.last.imageIndex, 5);
      expect(repo.synced.last.photoId, 'p1');
    });

    testWidgets('keeps the current page when toggling reader modes', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
      final repo = _ReaderFakeRepo(_photo(pageCount: 20));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: const [],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);
      expect(find.text('Page 1 / 20'), findsOneWidget);

      // 点击右侧 30% 区域翻到第 2 页，同时工具栏自动隐藏。
      await tester.tapAt(const Offset(760, 300));
      await _pumpReader(tester);
      expect(find.text('Page 2 / 20'), findsNothing);

      // 点击中央重新呼出工具栏，验证当前页为第 2 页。
      await tester.tapAt(const Offset(400, 300));
      await _pumpReader(tester);
      expect(find.text('Page 2 / 20'), findsOneWidget);

      // paged → scroll：跳回当前页。
      await tester.tap(find.byIcon(Icons.view_agenda_outlined));
      await _pumpReader(tester);
      expect(find.text('Page 2 / 20'), findsOneWidget);

      // scroll → paged：仍以当前页起跳。
      await tester.tap(find.byIcon(Icons.auto_stories_outlined));
      await _pumpReader(tester);
      expect(find.text('Page 2 / 20'), findsOneWidget);
    });

    testWidgets('scroll mode supports double tap zoom without hiding toolbar logic', (
      WidgetTester tester,
    ) async {
      final repo = _ReaderFakeRepo(_photo(pageCount: 5));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: const [],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);

      final viewerBefore = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(
        viewerBefore.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 1e-6),
      );
      expect(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)).physics,
        isA<AlwaysScrollableScrollPhysics>(),
      );

      // 双击滚动区内容放大，ListView 锁定滚动以让 InteractiveViewer 平移，工具栏保持在外层不被缩放。
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final viewerZoomed = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(
        viewerZoomed.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(2.0),
      );
      expect(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)).physics,
        isA<NeverScrollableScrollPhysics>(),
      );

      // 再次双击还原。
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        viewerZoomed.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 1e-6),
      );
      expect(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)).physics,
        isA<AlwaysScrollableScrollPhysics>(),
      );

      // 单击可切换工具栏隐藏/显示。
      expect(find.text('Chapter 1'), findsOneWidget);
      await tester.tapAt(const Offset(400, 300));
      await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
      expect(find.text('Chapter 1'), findsNothing);
    });

    testWidgets(
      'slider previews page while dragging and jumps on release in paged mode',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
        final repo = _ReaderFakeRepo(_photo(pageCount: 20));
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: _album(),
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);

        expect(find.text('Page 1 / 20'), findsOneWidget);
        final sliderFinder = find.byType(Slider);
        expect(sliderFinder, findsOneWidget);

        final rect = tester.getRect(sliderFinder);
        final gesture = await tester.startGesture(
          Offset(rect.left + 8, rect.center.dy),
        );
        await tester.pump();
        await gesture.moveTo(Offset(rect.center.dx, rect.center.dy));
        await tester.pump();

        // 拖动过程中仅预览页码，不触发实际跳页与进度同步。
        expect(find.text('Page 1 / 20'), findsNothing);
        expect(repo.synced.where((p) => p.imageIndex > 0), isEmpty);

        await gesture.up();
        await _pumpReader(tester);

        expect(repo.synced, isNotEmpty);
        final jumpedIndex = repo.synced.last.imageIndex;
        expect(jumpedIndex, greaterThanOrEqualTo(5));
        expect(find.text('Page ${jumpedIndex + 1} / 20'), findsOneWidget);
      },
    );

    testWidgets('slider jumps forward and back to page 1 in scroll mode', (
      WidgetTester tester,
    ) async {
      final repo = _ReaderFakeRepo(_photo(pageCount: 20));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: const [],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);

      final rect = tester.getRect(find.byType(Slider));
      final forward = await tester.startGesture(
        Offset(rect.left + 8, rect.center.dy),
      );
      await tester.pump();
      await forward.moveTo(Offset(rect.right - 8, rect.center.dy));
      await tester.pump();
      await forward.up();
      await _pumpReader(tester);
      await tester.pump(const Duration(seconds: 2));

      expect(repo.synced.last.imageIndex, greaterThanOrEqualTo(15));
      final jumpedPage = repo.synced.last.imageIndex + 1;
      expect(find.text('Page $jumpedPage / 20'), findsOneWidget);

      final backRect = tester.getRect(find.byType(Slider));
      final back = await tester.startGesture(
        Offset(backRect.right - 16, backRect.center.dy),
      );
      await tester.pump();
      await back.moveTo(Offset(backRect.left + 16, backRect.center.dy));
      await tester.pump();
      await back.up();
      await _pumpReader(tester);
      await tester.pump(const Duration(seconds: 2));

      expect(find.text('Page 1 / 20'), findsOneWidget);
      expect(repo.synced.last.imageIndex, 0);
    });

    testWidgets(
      'tapping page counter opens jump dialog, validates input, and jumps',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
        final repo = _ReaderFakeRepo(_photo(pageCount: 20));
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: _album(),
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);

        await tester.tap(find.text('Page 1 / 20'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Jump to page'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '99');
        await tester.tap(find.text('Jump'));
        await tester.pump();

        expect(
          find.text('Please enter a page between 1 and 20'),
          findsOneWidget,
        );
        expect(find.text('Jump to page'), findsOneWidget);

        await tester.enterText(find.byType(TextField), '12');
        await tester.tap(find.text('Jump'));
        await _pumpReader(tester);

        expect(find.text('Jump to page'), findsNothing);
        // 弹窗跳页后工具栏自动收起，点击屏幕中央呼出后可见第 12 页。
        expect(find.text('Page 12 / 20'), findsNothing);
        expect(repo.synced.last.imageIndex, 11);

        await tester.tapAt(const Offset(400, 300));
        await _pumpReader(tester);
        expect(find.text('Page 12 / 20'), findsOneWidget);
      },
    );

    testWidgets('slider shows floating preview pill and cancels on drag up', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
      final repo = _ReaderFakeRepo(_photo(pageCount: 20));
      await tester.pumpWidget(
        testable(
          ReaderScreen(
            photoId: 'p1',
            initialData: ReaderInitialData(
              album: _album(),
              progressList: const [],
            ),
          ),
          overrides: [apiRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await _pumpReader(tester);

      final rect = tester.getRect(find.byType(Slider));
      final gesture = await tester.startGesture(
        Offset(rect.left + 8, rect.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(Offset(rect.center.dx, rect.center.dy));
      await tester.pump();

      // 拖动期间底部栏和悬浮气泡均显示预览页码。
      expect(find.text('Page 1 / 20'), findsNothing);

      // 手指上滑超过阈值显示取消提示，松手后保持第 1 页不跳转。
      await gesture.moveTo(Offset(rect.center.dx, rect.center.dy - 80));
      await tester.pump();
      expect(find.text('Release to cancel'), findsOneWidget);

      await gesture.up();
      await _pumpReader(tester);
      expect(find.text('Page 1 / 20'), findsOneWidget);
      expect(repo.synced.where((p) => p.imageIndex > 0), isEmpty);
    });

    testWidgets(
      'scroll mode renders chapter footer prompt with and without next chapter',
      (WidgetTester tester) async {
        final multiChapterAlbum = AlbumDetail(
          albumId: '1',
          title: 'Album One',
          description: '',
          author: '',
          tags: const [],
          episodes: const [
            {'photo_id': 'p1', 'title': 'Chapter 1', 'index': 1},
            {'photo_id': 'p2', 'title': 'Chapter 2', 'index': 2},
          ],
        );
        final repo = _ReaderFakeRepo(_photo(pageCount: 2));
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: multiChapterAlbum,
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);

        // 跳到第 2 页再往下滑出底部提示。
        final rect = tester.getRect(find.byType(Slider));
        final jump = await tester.startGesture(
          Offset(rect.left + 16, rect.center.dy),
        );
        await tester.pump();
        await jump.moveTo(Offset(rect.right - 16, rect.center.dy));
        await tester.pump();
        await jump.up();
        await _pumpReader(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
        await _pumpReader(tester);

        expect(find.text('Keep scrolling for next chapter'), findsOneWidget);

        // 单章情况显示“已是最后一话”。
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              key: const ValueKey('single_chapter_reader'),
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: _album(),
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);
        final singleRect = tester.getRect(find.byType(Slider));
        final jumpSingle = await tester.startGesture(
          Offset(singleRect.left + 16, singleRect.center.dy),
        );
        await tester.pump();
        await jumpSingle.moveTo(
          Offset(singleRect.right - 16, singleRect.center.dy),
        );
        await tester.pump();
        await jumpSingle.up();
        await _pumpReader(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
        await _pumpReader(tester);

        expect(find.text('Already on the last chapter'), findsOneWidget);
      },
    );

    testWidgets(
      'paged mode shows boundary toast when tapping past first or last page',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'readerMode': 'paged'});
        final repo = _ReaderFakeRepo(_photo(pageCount: 1));
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: _album(),
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);

        await tester.tapAt(const Offset(40, 300));
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
        expect(find.text('Already on the first chapter'), findsOneWidget);

        await tester.tapAt(const Offset(760, 300));
        await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
        expect(find.text('Already on the last chapter'), findsOneWidget);

        await tester.pump(const Duration(seconds: 2));
        await _pumpReader(tester);
      },
    );

    testWidgets(
      'scroll mode jumps directly to exact page 30 without loading skipped pages and scrolls both ways',
      (WidgetTester tester) async {
        final repo = _ReaderFakeRepo(_photo(pageCount: 60));
        await tester.pumpWidget(
          testable(
            ReaderScreen(
              photoId: 'p1',
              initialData: ReaderInitialData(
                album: _album(),
                progressList: const [],
              ),
            ),
            overrides: [apiRepositoryProvider.overrideWithValue(repo)],
          ),
        );
        await _pumpReader(tester);

        expect(find.text('Page 1 / 60'), findsOneWidget);

        await tester.tap(find.text('Page 1 / 60'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.enterText(find.byType(TextField), '30');
        await tester.tap(find.text('Jump'));
        await _pumpReader(tester);

        // 跳过中间页直达第 30 页（index 29），中间页不应发起请求。
        expect(repo.synced.last.imageIndex, 29);
        for (var i = 6; i <= 25; i++) {
          expect(
            repo.requestedImageUrls,
            isNot(contains('https://example.com/p1_$i.jpg')),
          );
        }

        // 重新呼出工具栏确认准确停在第 30 页。
        await tester.tapAt(const Offset(400, 300));
        await _pumpReader(tester);
        expect(find.text('Page 30 / 60'), findsOneWidget);

        // 从锚点页向上回滚到上一页（第 29 页）。
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 1200));
        await _pumpReader(tester);
        expect(repo.synced.last.imageIndex, lessThan(29));
      },
    );
  });
}

/// 图片在测试中永不加载，ImagePlaceholder 的呼吸动效会让 pumpAndSettle
/// 超时；这里用固定次数的 pump 推进 resume 跳帧与可见性上报直到收敛，
/// 同时覆盖进度同步的 1 秒防抖窗口，避免遗留未完成的 Timer。
Future<void> _pumpReader(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}
