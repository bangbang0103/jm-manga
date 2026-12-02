import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:jm_manga/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/manga_repository.dart';
import '../data/direct_manga_repository.dart';
import '../widgets/error_placeholder.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/zoomable_viewer.dart';
import '../models/album.dart';
import '../models/reading_progress.dart';
import '../models/reader_initial_data.dart';
import '../providers/album_providers.dart';
import '../providers/config_provider.dart';
import '../providers/repository_provider.dart';
import '../utils/error_mapper.dart';
import '../utils/image_download.dart';
import '../utils/reader_progress.dart';
import '../utils/top_toast.dart';
import 'reader/paged_reader_view.dart';
import 'reader/reader_page_image.dart';
import 'reader/reader_toolbar.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  final String photoId;
  final ReaderInitialData? initialData;

  const ReaderScreen({super.key, required this.photoId, this.initialData});

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with WidgetsBindingObserver {
  late final ValueNotifier<bool> _toolbarVisible;
  late final ProviderContainer _container;
  late final MangaRepository _repo;

  String? _albumId;
  int _currentIndex = 0;
  bool _hasFinished = false;
  bool _dirtyProgress = false;
  static const ValueKey<String> _scrollCenterKey = ValueKey<String>(
    'reader_scroll_center',
  );

  Timer? _syncTimer;
  Timer? _preloadTimer;
  Future<void>? _pendingSync;
  ScrollController _scrollController = ScrollController();
  final List<ScrollController> _retiredScrollControllers = [];
  final TransformationController _scrollZoomController =
      TransformationController();
  final ValueNotifier<int> _visibilityTick = ValueNotifier<int>(0);
  final ValueNotifier<double> _nextChapterPullProgress = ValueNotifier<double>(
    0,
  );
  bool _isScrollZoomed = false;
  int _lastPreloadedIndex = -1;
  int _lastPreloadedTargetWidth = 0;
  bool _visibilityCheckScheduled = false;
  String? _pageStatePhotoId;
  int _pageStatePageCount = 0;
  String? _resumeAppliedForPhotoId;
  int _scrollAnchorIndex = 0;
  int _scrollJumpGeneration = 0;
  bool _openingChapter = false;
  double _scrollBottomOverscroll = 0;
  static const double _nextChapterTriggerExtent = 64.0;
  static const double _defaultFallbackAspectRatio = 0.7;
  double _lastFallbackAspectRatio = _defaultFallbackAspectRatio;
  final Map<String, double> _imageAspectRatios = {};
  final Map<String, int> _imageRetryCounts = {};
  final Map<int, ReaderPageVisibility> _visiblePages = {};
  ReaderMode _readerMode = ReaderMode.scroll;

  double get _effectiveFallbackAspectRatio => dynamicFallbackAspectRatio(
    _imageAspectRatios.values,
    defaultAspectRatio: _defaultFallbackAspectRatio,
  );

  final Map<String, String> _titleForAlbum = {};
  final Map<String, int> _episodeIndexForAlbum = {};
  final Map<String, int> _pageCountForAlbum = {};

  @override
  void initState() {
    super.initState();
    _toolbarVisible = ValueNotifier<bool>(true);
    _container = ProviderScope.containerOf(context, listen: false);
    _repo = _container.read(apiRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _preloadTimer?.cancel();
    if (_dirtyProgress) {
      unawaited(
        (_pendingSync ?? Future<void>.value()).whenComplete(
          _syncCurrentProgress,
        ),
      );
    }
    _toolbarVisible.dispose();
    _visibilityTick.dispose();
    _nextChapterPullProgress.dispose();
    _scrollZoomController.dispose();
    _scrollController.dispose();
    for (final controller in _retiredScrollControllers) {
      controller.dispose();
    }
    _retiredScrollControllers.clear();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _resetScrollController() {
    final oldController = _scrollController;
    _scrollController = ScrollController();
    _retiredScrollControllers.add(oldController);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiredScrollControllers.remove(oldController)) {
        oldController.dispose();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_flushSync());
    }
  }

  Future<void> _flushSync() async {
    _syncTimer?.cancel();
    if (_pendingSync != null) {
      await _pendingSync;
    }
    if (_dirtyProgress) {
      await _syncCurrentProgress();
    }
  }

  void _invalidateAlbum() {
    final albumId = _albumId;
    if (albumId == null) return;
    _container.invalidate(albumDetailProvider(albumId));
    _container.invalidate(albumProgressProvider(albumId));
    _container.invalidate(homeRecentProgressProvider);
  }

  Future<void> _openChapter(String? photoId, AlbumDetail album) async {
    if (photoId == null || photoId.isEmpty || _openingChapter) return;
    _openingChapter = true;
    try {
      _preloadTimer?.cancel();
      final repo = _repo;
      if (repo is DirectMangaRepository) {
        repo.imageService.cancelPendingPreloads();
      }
      await _flushSync();
      _invalidateAlbum();
      List<ReadingProgress> latestProgress = const [];
      try {
        latestProgress = await _repo.getAlbumProgress(album.albumId);
      } catch (_) {}
      if (!mounted) return;
      context.replace(
        '/reader/$photoId',
        extra: ReaderInitialData(album: album, progressList: latestProgress),
      );
    } finally {
      if (mounted) {
        _openingChapter = false;
      }
    }
  }

  void _toggleReaderMode() {
    final next = _readerMode == ReaderMode.paged
        ? ReaderMode.scroll
        : ReaderMode.paged;
    _scrollZoomController.value = Matrix4.identity();
    _isScrollZoomed = false;
    if (next == ReaderMode.scroll) {
      _visiblePages.clear();
      _scrollAnchorIndex = _currentIndex;
      _scrollJumpGeneration += 1;
      _resetScrollController();
    }
    ref.read(configProvider.notifier).setReaderMode(next);
  }

  ReadingProgress? _findProgress(
    List<ReadingProgress> progressList,
    String photoId,
  ) {
    for (final p in progressList) {
      if (p.photoId == photoId) return p;
    }
    return null;
  }

  void _scheduleResume(
    String photoId,
    int imageIndex,
    int pageCount, {
    bool isFinished = false,
  }) {
    if (_resumeAppliedForPhotoId == photoId) return;
    final target = resumeTargetIndex(imageIndex, pageCount);
    if (target == null) return;
    _resumeAppliedForPhotoId = photoId;
    _currentIndex = target;
    if (_readerMode == ReaderMode.scroll) {
      _scrollAnchorIndex = target;
    }
    _hasFinished = isFinished || isFinishedPage(target, pageCount);
    _dirtyProgress = true;
    _scheduleSync();
  }

  void _jumpToPage(int index, {required int pageCount, bool hideToolbar = false}) {
    if (pageCount <= 0) return;
    final target = index.clamp(0, pageCount - 1).toInt();
    _preloadTimer?.cancel();
    _lastPreloadedIndex = -1;
    final repo = _repo;
    if (repo is DirectMangaRepository) {
      repo.imageService.cancelPendingPreloads();
    }
    if (hideToolbar) {
      _toolbarVisible.value = false;
    }
    _scrollZoomController.value = Matrix4.identity();
    _isScrollZoomed = false;
    if (_readerMode == ReaderMode.scroll) {
      _visiblePages.clear();
      _scrollBottomOverscroll = 0;
      _nextChapterPullProgress.value = 0;
      _scrollAnchorIndex = target;
      _scrollJumpGeneration += 1;
      _resetScrollController();
    }
    setState(() {
      _currentIndex = target;
      if (isFinishedPage(target, pageCount)) {
        _hasFinished = true;
      }
    });
    _scheduleSync();
  }

  Future<void> _syncCurrentProgress() async {
    final albumId = _albumId;
    if (albumId == null) return;

    final state = _progressState;
    if (state == null) return;

    _dirtyProgress = false;
    final future = _repo.syncProgress(
      ReadingProgress(
        albumId: albumId,
        photoId: state.photoId,
        title: state.title,
        imageIndex: _currentIndex,
        isFinished: _hasFinished,
        lastReadAt: DateTime.now().toUtc().toIso8601String(),
        episodeIndex: state.episodeIndex,
        pageCount: state.pageCount,
      ),
    );
    _pendingSync = future;
    try {
      await future;
    } catch (_) {
      // 进度同步失败不应影响阅读器退出。
    } finally {
      if (_pendingSync == future) {
        _pendingSync = null;
      }
    }
  }

  void _scheduleSync() {
    _dirtyProgress = true;
    _syncTimer?.cancel();
    _syncTimer = Timer(readerProgressSyncDebounce, _syncCurrentProgress);
  }

  void _schedulePreloadImages(
    List<String> urls, {
    required int preloadCount,
    required int targetImageWidth,
  }) {
    if (!mounted || urls.isEmpty || targetImageWidth <= 0) return;
    if (_currentIndex == _lastPreloadedIndex &&
        targetImageWidth == _lastPreloadedTargetWidth) {
      return;
    }
    _preloadTimer?.cancel();
    _preloadTimer = Timer(readerPreloadDebounce, () {
      if (!mounted) return;
      _preloadImages(
        urls,
        preloadCount: preloadCount,
        targetImageWidth: targetImageWidth,
      );
    });
  }

  void _preloadImages(
    List<String> urls, {
    required int preloadCount,
    required int targetImageWidth,
  }) {
    if (!mounted || urls.isEmpty || targetImageWidth <= 0) return;
    if (_currentIndex == _lastPreloadedIndex &&
        targetImageWidth == _lastPreloadedTargetWidth) {
      return;
    }
    _lastPreloadedIndex = _currentIndex;
    _lastPreloadedTargetWidth = targetImageWidth;
    final range = preloadRange(
      currentIndex: _currentIndex,
      urlCount: urls.length,
      preloadCount: preloadCount,
      preloadBefore: 1,
    );
    if (range == null) return;

    final repo = _repo;
    ImageProvider preloadProviderFor(String url) {
      final base = repo is DirectMangaRepository
          ? repo.preloadImageProvider(url)
          : repo.imageProvider(url);
      return ResizeImage(base, width: targetImageWidth);
    }

    final center = _currentIndex.clamp(range.start, range.end).toInt();
    final orderedIndices = <int>[center];
    for (var offset = 1; ; offset++) {
      final after = center + offset;
      final before = center - offset;
      var added = false;
      if (after <= range.end) {
        orderedIndices.add(after);
        added = true;
      }
      if (before >= range.start) {
        orderedIndices.add(before);
        added = true;
      }
      if (!added) break;
    }

    for (final i in orderedIndices) {
      unawaited(
        precacheImage(preloadProviderFor(urls[i]), context).catchError((_) {}),
      );
    }
  }

  void _setCurrentIndex(int index, {required int pageCount}) {
    final safeIndex = clampedPageChange(
      index,
      currentIndex: _currentIndex,
      pageCount: pageCount,
    );
    if (safeIndex == null) return;
    setState(() {
      _currentIndex = safeIndex;
      if (isFinishedPage(_currentIndex, pageCount)) {
        _hasFinished = true;
      }
    });
    _scheduleSync();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckScheduled) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _visibilityCheckScheduled = false;
      _visibilityTick.value += 1;
    });
  }

  void _handlePageVisibilityChanged(
    ReaderPageVisibility visibility, {
    required int pageCount,
  }) {
    if (!isValidPageIndex(visibility.index, pageCount)) return;
    updateVisiblePages(_visiblePages, visibility);

    final index = currentIndexFromVisibility(
      _visiblePages.values,
      currentTick: _visibilityTick.value,
      pageCount: pageCount,
    );
    if (index != null) {
      _setCurrentIndex(index, pageCount: pageCount);
    }
  }

  void _handleImageAspectRatio(String url, double aspectRatio) {
    if (!mounted || !aspectRatio.isFinite || aspectRatio <= 0) return;
    final previous = _imageAspectRatios[url];
    if (previous != null && (previous - aspectRatio).abs() < 0.001) return;
    _imageAspectRatios[url] = aspectRatio;
    final nextFallback = _effectiveFallbackAspectRatio;
    if ((nextFallback - _lastFallbackAspectRatio).abs() > 0.05) {
      setState(() {
        _lastFallbackAspectRatio = nextFallback;
      });
    }
  }

  void _preparePageState(PhotoDetail photo) {
    if (_pageStatePhotoId == photo.photoId &&
        _pageStatePageCount == photo.imageUrls.length) {
      return;
    }

    _pageStatePhotoId = photo.photoId;
    _pageStatePageCount = photo.imageUrls.length;
    _visiblePages.clear();
    _imageAspectRatios.clear();
    _lastFallbackAspectRatio = _defaultFallbackAspectRatio;
    _scrollBottomOverscroll = 0;
    _nextChapterPullProgress.value = 0;
    _scrollZoomController.value = Matrix4.identity();
    _isScrollZoomed = false;
    _lastPreloadedIndex = -1;
    _lastPreloadedTargetWidth = 0;
    if (_resumeAppliedForPhotoId != photo.photoId) {
      _currentIndex = 0;
      _scrollAnchorIndex = 0;
      _scrollJumpGeneration += 1;
      _resetScrollController();
      _hasFinished = isFinishedPage(0, photo.imageUrls.length);
      if (photo.imageUrls.isNotEmpty) {
        _scheduleSync();
      }
    }
  }

  _ReaderProgressState? get _progressState {
    final albumId = _albumId;
    if (albumId == null) return null;
    return _ReaderProgressState(
      albumId: albumId,
      photoId: widget.photoId,
      title: _titleForAlbum[albumId],
      episodeIndex: _episodeIndexForAlbum[albumId],
      pageCount: _pageCountForAlbum[albumId],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final initialData = widget.initialData;
    final photoAsync = ref.watch(photoDetailProvider(widget.photoId));
    final photoAlbumId = photoAsync.valueOrNull?.albumId;
    final needsAlbum =
        photoAlbumId != null &&
        (initialData == null || initialData.album.albumId != photoAlbumId);
    final albumAsync = needsAlbum
        ? ref.watch(albumDetailProvider(photoAlbumId))
        : null;
    final showAppBar =
        (photoAsync.isLoading && !photoAsync.hasValue) ||
        photoAsync.hasError ||
        (albumAsync != null &&
            ((albumAsync.isLoading && !albumAsync.hasValue) ||
                albumAsync.hasError));
    final appBarTitle =
        initialData?.album.title ?? photoAsync.valueOrNull?.title ?? '';

    return PopScope(
      onPopInvokedWithResult: (didPop, result) async {
        await _flushSync();
        _invalidateAlbum();
      },
      child: Scaffold(
        backgroundColor: theme.colorScheme.surface,
        appBar: showAppBar
            ? AppBar(leading: const BackButton(), title: Text(appBarTitle))
            : null,
        body: photoAsync.when(
          data: (photo) {
            if (initialData != null &&
                initialData.album.albumId == photo.albumId) {
              return _buildReaderContent(
                context,
                ref,
                photo: photo,
                album: initialData.album,
                progressList: initialData.progressList,
              );
            }

            if (albumAsync == null) {
              return const SizedBox.shrink();
            }

            return albumAsync.when(
              data: (album) {
                final progressAsync = ref.watch(
                  albumProgressProvider(album.albumId),
                );
                if (progressAsync.isLoading && !progressAsync.hasValue) {
                  return const AppLoadingIndicator(size: 28);
                }
                final progressList = progressAsync.valueOrNull ?? const [];
                return _buildReaderContent(
                  context,
                  ref,
                  photo: photo,
                  album: album,
                  progressList: progressList,
                );
              },
              loading: () => const AppLoadingIndicator(size: 28),
              error: (e, _) => ErrorPlaceholder(
                message: mapErrorToUserMessage(e, l10n),
                onRetry: () =>
                    ref.invalidate(albumDetailProvider(photo.albumId)),
                retryLabel: l10n.actionRetry,
              ),
            );
          },
          loading: () => const AppLoadingIndicator(size: 28),
          error: (e, _) => ErrorPlaceholder(
            message: mapErrorToUserMessage(e, l10n),
            onRetry: () => ref.invalidate(photoDetailProvider(widget.photoId)),
            retryLabel: l10n.actionRetry,
          ),
        ),
      ),
    );
  }

  Widget _buildReaderContent(
    BuildContext context,
    WidgetRef ref, {
    required PhotoDetail photo,
    required AlbumDetail album,
    required List<ReadingProgress> progressList,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final favoriteIdsAsync = ref.watch(favoriteAlbumIdsProvider);
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final targetImageWidth = (screenWidth * mediaQuery.devicePixelRatio)
        .toInt();
    final preloadCount = ref.read(configProvider).preloadCount;
    final readerMode = ref.watch(configProvider.select((c) => c.readerMode));
    _readerMode = readerMode;

    if (_albumId != album.albumId) {
      _albumId = album.albumId;
    }
    _titleForAlbum[album.albumId] = album.title;

    final savedProgress = _findProgress(progressList, photo.photoId);
    if (savedProgress != null) {
      _scheduleResume(
        photo.photoId,
        savedProgress.imageIndex,
        photo.imageUrls.length,
        isFinished: savedProgress.isFinished,
      );
    }

    final isFavorite =
        favoriteIdsAsync.valueOrNull?.contains(album.albumId) ??
        album.isFavorite;
    final episodes = album.episodes;
    final currentIndex = episodes.indexWhere(
      (ep) => ep['photo_id'] == photo.photoId,
    );
    final episodeIndex = currentIndex >= 0 ? currentIndex : null;
    _episodeIndexForAlbum[album.albumId] = episodeIndex ?? 0;
    _pageCountForAlbum[album.albumId] = photo.imageUrls.length;
    final hasPrev = currentIndex > 0;
    final hasNext = currentIndex >= 0 && currentIndex < episodes.length - 1;
    final prevPhotoId = hasPrev
        ? episodes[currentIndex - 1]['photo_id']?.toString()
        : null;
    final nextPhotoId = hasNext
        ? episodes[currentIndex + 1]['photo_id']?.toString()
        : null;

    _preparePageState(photo);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _schedulePreloadImages(
        photo.imageUrls,
        preloadCount: preloadCount,
        targetImageWidth: targetImageWidth,
      );
      _visibilityTick.value += 1;
    });

    final toolbar = ValueListenableBuilder<bool>(
      valueListenable: _toolbarVisible,
      builder: (context, showToolbar, child) {
        return ReaderToolbar(
          visible: showToolbar,
          title: photo.title,
          currentIndex: _currentIndex,
          pageCount: photo.imageUrls.length,
          hasFinished: _hasFinished,
          hasPrevious: hasPrev,
          hasNext: hasNext,
          onPrevious: () => _openChapter(prevPhotoId, album),
          onNext: () => _openChapter(nextPhotoId, album),
          album: album,
          isFavorite: isFavorite,
          readerMode: readerMode,
          onToggleReaderMode: _toggleReaderMode,
          onJumpToPage: (index, {hideToolbar = false}) => _jumpToPage(
            index,
            pageCount: photo.imageUrls.length,
            hideToolbar: hideToolbar,
          ),
        );
      },
    );

    if (readerMode == ReaderMode.paged) {
      return Stack(
        children: [
          PagedReaderView(
            imageUrls: photo.imageUrls,
            targetIndex: _currentIndex,
            imageProviderFor: (url) =>
                ResizeImage(_repo.imageProvider(url), width: targetImageWidth),
            onPageChanged: (index) {
              if (_toolbarVisible.value) {
                _toolbarVisible.value = false;
              }
              _setCurrentIndex(index, pageCount: photo.imageUrls.length);
            },
            onLongPressPage: (url, index) => showImageDownloadSheet(
              context,
              ref,
              url: url,
              fallbackName: '${widget.photoId}_$index.jpg',
            ),
            onToggleToolbar: () =>
                _toolbarVisible.value = !_toolbarVisible.value,
            onClearBackoff: () {
              if (_repo is DirectMangaRepository) {
                _repo.imageService.clearBackoff();
              }
            },
            onReachStartBoundary: () {
              if (hasPrev) {
                unawaited(_openChapter(prevPhotoId, album));
              } else {
                TopToast.show(context, l10n.readerFirstChapterHint);
              }
            },
            onReachEndBoundary: () {
              if (hasNext) {
                unawaited(_openChapter(nextPhotoId, album));
              } else {
                TopToast.show(context, l10n.readerLastChapterHint);
              }
            },
            loadingMessage: l10n.imageLoading,
            failedMessage: l10n.imageLoadFailed,
          ),
          toolbar,
        ],
      );
    }

    return Stack(
      children: [
        ZoomableViewer(
          controller: _scrollZoomController,
          onTapUp: (_) => _toolbarVisible.value = !_toolbarVisible.value,
          onZoomChanged: (zoomed) {
            if (zoomed != _isScrollZoomed) {
              setState(() => _isScrollZoomed = zoomed);
            }
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollUpdateNotification ||
                  notification is ScrollEndNotification ||
                  notification is UserScrollNotification) {
                _scheduleVisibilityCheck();
              }
              if (notification is UserScrollNotification &&
                  notification.direction != ScrollDirection.idle &&
                  _toolbarVisible.value) {
                _toolbarVisible.value = false;
              }
              if (hasNext && !_openingChapter) {
                if (notification is ScrollUpdateNotification) {
                  final metrics = notification.metrics;
                  if (notification.dragDetails != null) {
                    if (metrics.pixels > metrics.maxScrollExtent) {
                      _nextChapterPullProgress.value =
                          ((metrics.pixels - metrics.maxScrollExtent) /
                                  _nextChapterTriggerExtent)
                              .clamp(0.0, 1.0);
                    } else if (metrics.pixels < metrics.maxScrollExtent - 2) {
                      _scrollBottomOverscroll = 0;
                      if (_nextChapterPullProgress.value != 0) {
                        _nextChapterPullProgress.value = 0;
                      }
                    }
                  } else if (_nextChapterPullProgress.value >= 1.0) {
                    _scrollBottomOverscroll = 0;
                    _nextChapterPullProgress.value = 0;
                    unawaited(_openChapter(nextPhotoId, album));
                  }
                } else if (notification is OverscrollNotification &&
                    notification.dragDetails != null) {
                  if (notification.overscroll > 0) {
                    _scrollBottomOverscroll += notification.overscroll;
                    _nextChapterPullProgress.value =
                        (_scrollBottomOverscroll / _nextChapterTriggerExtent)
                            .clamp(0.0, 1.0);
                  }
                } else if (notification is ScrollEndNotification) {
                  final ready = _nextChapterPullProgress.value >= 1.0;
                  _scrollBottomOverscroll = 0;
                  _nextChapterPullProgress.value = 0;
                  if (ready) {
                    unawaited(_openChapter(nextPhotoId, album));
                  }
                }
              }
              return false;
            },
            child: CustomScrollView(
              key: ValueKey('reader_scroll_${photo.photoId}_$_scrollJumpGeneration'),
              controller: _scrollController,
              physics: _isScrollZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const AlwaysScrollableScrollPhysics(),
              center: photo.imageUrls.isEmpty ? null : _scrollCenterKey,
              slivers: [
                if (photo.imageUrls.isNotEmpty) ...[
                  if (_scrollAnchorIndex.clamp(0, photo.imageUrls.length - 1) > 0)
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) {
                          final anchor = _scrollAnchorIndex
                              .clamp(0, photo.imageUrls.length - 1)
                              .toInt();
                          final pageIndex = anchor - 1 - i;
                          return _buildScrollPageItem(
                            context,
                            l10n: l10n,
                            photo: photo,
                            index: pageIndex,
                            targetImageWidth: targetImageWidth,
                          );
                        },
                        childCount: _scrollAnchorIndex
                            .clamp(0, photo.imageUrls.length - 1)
                            .toInt(),
                      ),
                    ),
                  SliverList(
                    key: _scrollCenterKey,
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final anchor = _scrollAnchorIndex
                            .clamp(0, photo.imageUrls.length - 1)
                            .toInt();
                        final pageIndex = anchor + i;
                        if (pageIndex == photo.imageUrls.length) {
                          return _buildScrollChapterFooter(
                            context,
                            l10n: l10n,
                            album: album,
                            hasNext: hasNext,
                            nextPhotoId: nextPhotoId,
                          );
                        }
                        return _buildScrollPageItem(
                          context,
                          l10n: l10n,
                          photo: photo,
                          index: pageIndex,
                          targetImageWidth: targetImageWidth,
                        );
                      },
                      childCount:
                          photo.imageUrls.length -
                          _scrollAnchorIndex
                              .clamp(0, photo.imageUrls.length - 1)
                              .toInt() +
                          1,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        toolbar,
      ],
    );
  }

  Widget _buildScrollPageItem(
    BuildContext context, {
    required AppLocalizations l10n,
    required PhotoDetail photo,
    required int index,
    required int targetImageWidth,
  }) {
    final url = photo.imageUrls[index];
    final retryCount = _imageRetryCounts[url] ?? 0;
    final imageProvider = ResizeImage(
      _repo.imageProvider(url),
      width: targetImageWidth,
    );
    final placeholderAspectRatio =
        _imageAspectRatios[url] ?? _effectiveFallbackAspectRatio;
    return GestureDetector(
      onLongPress: () => showImageDownloadSheet(
        context,
        ref,
        url: url,
        fallbackName: '${widget.photoId}_$index.jpg',
      ),
      behavior: HitTestBehavior.translucent,
      child: ReaderPageImage(
        key: ValueKey('reader_image_${url}_$retryCount'),
        index: index,
        imageProvider: imageProvider,
        scrollController: _scrollController,
        visibilityTick: _visibilityTick,
        placeholderAspectRatio: placeholderAspectRatio,
        loadingMessage: l10n.imageLoading,
        failedMessage: l10n.imageLoadFailed,
        onVisibilityChanged: (visibility) => _handlePageVisibilityChanged(
          visibility,
          pageCount: photo.imageUrls.length,
        ),
        onAspectRatioChanged: (aspectRatio) =>
            _handleImageAspectRatio(url, aspectRatio),
        onRetry: () {
          if (_repo is DirectMangaRepository) {
            _repo.imageService.clearBackoff();
          }
          setState(() {
            _imageRetryCounts[url] = retryCount + 1;
          });
        },
      ),
    );
  }

  Widget _buildScrollChapterFooter(
    BuildContext context, {
    required AppLocalizations l10n,
    required AlbumDetail album,
    required bool hasNext,
    required String? nextPhotoId,
  }) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 112,
        child: Center(
          child: hasNext
              ? ValueListenableBuilder<double>(
                  valueListenable: _nextChapterPullProgress,
                  builder: (context, progress, _) {
                    final ready = progress >= 1.0;
                    final color = ready
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant;
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openChapter(nextPhotoId, album),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              ready
                                  ? Icons.keyboard_double_arrow_up_rounded
                                  : Icons.keyboard_arrow_up_rounded,
                              color: color,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              ready
                                  ? l10n.readerReleaseNextChapter
                                  : l10n.readerPullNextChapter,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: color,
                                fontWeight: ready
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                )
              : Text(
                  l10n.readerLastChapterHint,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
        ),
      ),
    );
  }
}

class _ReaderProgressState {
  final String albumId;
  final String photoId;
  final String? title;
  final int? episodeIndex;
  final int? pageCount;

  _ReaderProgressState({
    required this.albumId,
    required this.photoId,
    required this.title,
    required this.episodeIndex,
    required this.pageCount,
  });
}
