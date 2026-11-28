import 'dart:async';

import 'package:flutter/material.dart';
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
  Timer? _syncTimer;
  Future<void>? _pendingSync;
  final List<GlobalKey> _imageKeys = [];
  final ScrollController _scrollController = ScrollController();
  final TransformationController _scrollZoomController =
      TransformationController();
  final ValueNotifier<int> _visibilityTick = ValueNotifier<int>(0);
  bool _isScrollZoomed = false;
  int _lastPreloadedIndex = -1;
  int _lastPreloadedTargetWidth = 0;
  bool _visibilityCheckScheduled = false;
  String? _pageStatePhotoId;
  String? _resumeAppliedForPhotoId;
  int _resumeAttempts = 0;
  bool _resumeJumpActive = false;
  static const double _fallbackAspectRatio = 0.7;
  double _fallbackItemExtent = 400;
  List<double> _estimatedItemExtents = const [];
  final Map<String, double> _imageAspectRatios = {};
  final Map<String, int> _imageRetryCounts = {};
  final Map<int, ReaderPageVisibility> _visiblePages = {};
  ReaderMode _readerMode = ReaderMode.scroll;
  bool _needsScrollJump = false;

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
    if (_dirtyProgress) {
      unawaited(
        (_pendingSync ?? Future<void>.value()).whenComplete(
          _syncCurrentProgress,
        ),
      );
    }
    _toolbarVisible.dispose();
    _visibilityTick.dispose();
    _scrollZoomController.dispose();
    _scrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
    if (photoId == null || photoId.isEmpty) return;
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
  }

  void _toggleReaderMode() {
    final next = _readerMode == ReaderMode.paged
        ? ReaderMode.scroll
        : ReaderMode.paged;
    _scrollZoomController.value = Matrix4.identity();
    _isScrollZoomed = false;
    if (next == ReaderMode.scroll) {
      _needsScrollJump = true;
      _resumeAttempts = 0;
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
    _resumeAttempts = 0;
    _currentIndex = target;
    _hasFinished = isFinished || isFinishedPage(target, pageCount);
    _dirtyProgress = true;
    _scheduleSync();
    if (_readerMode == ReaderMode.scroll && target > 0) {
      _resumeJumpActive = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _resumeToIndex(target),
      );
    }
  }

  void _resumeToIndex(int index) {
    if (_readerMode == ReaderMode.paged) {
      _resumeJumpActive = false;
      return;
    }
    if (!mounted || !isResumableIndex(index, _imageKeys.length)) {
      _resumeJumpActive = false;
      return;
    }

    final keyContext = _imageKeys[index].currentContext;
    if (keyContext != null) {
      Scrollable.ensureVisible(
        keyContext,
        duration: Duration.zero,
        alignment: 0,
      );
      _resumeJumpActive = false;
      _scheduleVisibilityCheck();
      return;
    }

    if (_scrollController.hasClients && canAttemptResumeJump(_resumeAttempts)) {
      _resumeAttempts += 1;
      final targetOffset = estimatedOffsetForIndex(
        index,
        itemExtents: _estimatedItemExtents,
        fallbackExtent: _fallbackItemExtent,
      );
      final maxOffset = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(targetOffset.clamp(0.0, maxOffset).toDouble());
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _resumeToIndex(index),
      );
    } else {
      _resumeJumpActive = false;
    }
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

  void _preloadImages(
    List<String> urls, {
    required int preloadCount,
    required int targetImageWidth,
  }) {
    if (!mounted) return;
    if (_currentIndex == _lastPreloadedIndex &&
        targetImageWidth == _lastPreloadedTargetWidth) {
      return;
    }
    _lastPreloadedIndex = _currentIndex;
    _lastPreloadedTargetWidth = targetImageWidth;
    if (targetImageWidth <= 0) return;
    final range = preloadRange(
      currentIndex: _currentIndex,
      urlCount: urls.length,
      preloadCount: preloadCount,
    );
    if (range == null) return;
    for (int i = range.start; i <= range.end; i++) {
      final url = urls[i];
      unawaited(
        precacheImage(
          ResizeImage(_repo.imageProvider(url), width: targetImageWidth),
          context,
        ).catchError((_) {}),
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
    if (_resumeJumpActive) return;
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

  void _updateEstimatedItemExtents(List<String> urls, double viewportWidth) {
    final estimate = estimateItemExtents(
      urls: urls,
      viewportWidth: viewportWidth,
      fallbackAspectRatio: _fallbackAspectRatio,
      imageAspectRatios: _imageAspectRatios,
    );
    if (estimate == null) return;
    _fallbackItemExtent = estimate.fallbackExtent;
    _estimatedItemExtents = estimate.itemExtents;
  }

  void _handleImageAspectRatio(String url, double aspectRatio) {
    if (!mounted || !aspectRatio.isFinite || aspectRatio <= 0) return;
    final previous = _imageAspectRatios[url];
    if (previous != null && (previous - aspectRatio).abs() < 0.001) return;
    _imageAspectRatios[url] = aspectRatio;
  }

  void _preparePageState(PhotoDetail photo) {
    if (_pageStatePhotoId == photo.photoId &&
        _imageKeys.length == photo.imageUrls.length) {
      return;
    }

    _pageStatePhotoId = photo.photoId;
    _visiblePages.clear();
    _scrollZoomController.value = Matrix4.identity();
    _isScrollZoomed = false;
    _imageKeys
      ..clear()
      ..addAll(List.generate(photo.imageUrls.length, (_) => GlobalKey()));
    _lastPreloadedIndex = -1;
    _lastPreloadedTargetWidth = 0;
    if (_resumeAppliedForPhotoId != photo.photoId) {
      _currentIndex = 0;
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
    _updateEstimatedItemExtents(photo.imageUrls, screenWidth);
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
      _preloadImages(
        photo.imageUrls,
        preloadCount: preloadCount,
        targetImageWidth: targetImageWidth,
      );
      if (readerMode == ReaderMode.scroll && _needsScrollJump) {
        _needsScrollJump = false;
        _resumeJumpActive = _currentIndex > 0;
        _resumeToIndex(_currentIndex);
      }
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
            onPageChanged: (index) =>
                _setCurrentIndex(index, pageCount: photo.imageUrls.length),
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
              return false;
            },
            child: ListView.builder(
              controller: _scrollController,
              physics: _isScrollZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const AlwaysScrollableScrollPhysics(),
              itemCount: photo.imageUrls.length,
              itemBuilder: (context, index) {
                final url = photo.imageUrls[index];
                final retryCount = _imageRetryCounts[url] ?? 0;
                final imageProvider = ResizeImage(
                  _repo.imageProvider(url),
                  width: targetImageWidth,
                );
                final placeholderAspectRatio =
                    _imageAspectRatios[url] ?? _fallbackAspectRatio;
                return GestureDetector(
                  key: _imageKeys[index],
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
                    onVisibilityChanged: (visibility) =>
                        _handlePageVisibilityChanged(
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
              },
            ),
          ),
        ),
        toolbar,
      ],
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
