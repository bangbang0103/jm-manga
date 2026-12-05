import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jm_manga/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/album.dart';
import '../models/reading_progress.dart';
import '../models/reader_initial_data.dart';
import '../widgets/animated_favorite_button.dart';
import '../widgets/comment_list.dart';
import '../widgets/error_placeholder.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/max_width_center.dart';
import '../widgets/retryable_image.dart';
import '../widgets/tag_chip.dart';
import '../widgets/zoomable_viewer.dart';
import '../providers/album_providers.dart';
import '../providers/repository_provider.dart';
import '../data/favorite_service.dart';
import '../utils/error_mapper.dart';
import '../utils/favorite_action.dart';
import '../utils/image_download.dart';
import '../utils/top_toast.dart';

class AlbumDetailScreen extends ConsumerStatefulWidget {
  final String albumId;

  const AlbumDetailScreen({super.key, required this.albumId});

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _outerScrollController = ScrollController();
  bool _chapterAscending = true;
  bool _showScrollToTop = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _outerScrollController.addListener(() {
      final show = _outerScrollController.offset > 400;
      if (show != _showScrollToTop) {
        setState(() => _showScrollToTop = show);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _outerScrollController.dispose();
    super.dispose();
  }

  Future<void> _copyText(BuildContext context, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    await HapticFeedback.lightImpact();
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (context.mounted) {
      TopToast.show(
        context,
        AppLocalizations.of(context)!.copiedToClipboard,
        type: TopToastType.success,
      );
    }
  }

  Widget _buildAuthorsSection(
    BuildContext context,
    AlbumDetail album,
    ThemeData theme,
    AppLocalizations l10n,
  ) {
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final authorLinkStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.primary,
    );
    final authors = album.authors;
    if (authors.isEmpty) {
      return Text(l10n.authorLabel(album.author), style: labelStyle);
    }

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      children: [
        Text(l10n.authorLabel(''), style: labelStyle),
        for (var i = 0; i < authors.length; i++) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.push(
              '/search?q=${Uri.encodeComponent(authors[i])}',
            ),
            onLongPress: () => _copyText(context, authors[i]),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(authors[i], style: authorLinkStyle),
            ),
          ),
          if (i < authors.length - 1) Text(', ', style: labelStyle),
        ],
      ],
    );
  }

  void _showCover(BuildContext context, String imageUrl) {
    final imageProvider = ref
        .read(apiRepositoryProvider)
        .imageProvider(imageUrl);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ZoomableViewer(
              minScale: 0.5,
              maxScale: 4,
              tapBehavior: HitTestBehavior.translucent,
              onLongPress: () => showImageDownloadSheet(
                dialogContext,
                ref,
                url: imageUrl,
                fallbackName: 'cover.jpg',
              ),
              child: SizedBox.expand(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: RetryableImage(
                    imageProvider: imageProvider,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              right: 16,
              child: SafeArea(
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 32),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toggleChapterSort() {
    setState(() {
      _chapterAscending = !_chapterAscending;
    });
  }

  String _stringValue(dynamic value) => value == null ? '' : value.toString();

  ReadingProgress? _findProgress(
    List<ReadingProgress> progressList,
    String photoId,
  ) {
    for (final p in progressList) {
      if (p.photoId == photoId) return p;
    }
    return null;
  }

  String? _resumePhotoId(
    List<Map<String, dynamic>> episodes,
    List<ReadingProgress> progressList,
  ) {
    if (episodes.isEmpty) return null;
    if (progressList.isEmpty) {
      return _stringValue(episodes.first['photo_id']);
    }

    final sorted = progressList.toList()
      ..sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
    final latest = sorted.first;
    if (!latest.isFinished) return latest.photoId;

    for (final ep in episodes) {
      final photoId = _stringValue(ep['photo_id']);
      if (photoId.isEmpty) continue;
      final progress = _findProgress(progressList, photoId);
      if (progress == null || !progress.isFinished) return photoId;
    }

    return _stringValue(episodes.first['photo_id']);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final albumAsync = ref.watch(albumDetailProvider(widget.albumId));
    final progressAsync = ref.watch(albumProgressProvider(widget.albumId));
    final favoriteStatusAsync = ref.watch(
      favoriteStatusProvider(widget.albumId),
    );
    final showAppBar = !albumAsync.hasValue || albumAsync.hasError;

    return Scaffold(
      appBar: showAppBar
          ? AppBar(leading: const BackButton(), title: const SizedBox.shrink())
          : null,
      body: albumAsync.when(
        data: (album) {
          final progressList = progressAsync.valueOrNull ?? [];
          final repo = ref.read(apiRepositoryProvider);
          final coverUrl = album.coverUrl ?? repo.coverUrl(album.albumId);

          return NestedScrollView(
            controller: _outerScrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            headerSliverBuilder: (context, innerBoxIsScrolled) {
              return [
                SliverAppBar(
                  pinned: true,
                  title: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onLongPress: () => _copyText(context, album.title),
                          child: Text(
                            album.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onLongPress: () => _copyText(context, album.albumId),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '#${album.albumId}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          onTap: () => _showCover(context, coverUrl),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: 120,
                              child: AspectRatio(
                                aspectRatio: 2 / 3,
                                child: RetryableImage(
                                  imageProvider: repo.imageProvider(coverUrl),
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              GestureDetector(
                                onLongPress: () =>
                                    _copyText(context, album.title),
                                child: Text(
                                  album.title,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              _buildAuthorsSection(context, album, theme, l10n),
                              if (album.likes != null || album.views != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    [
                                      if (album.likes != null)
                                        l10n.likesLabel(album.likes!),
                                      if (album.views != null)
                                        l10n.viewsLabel(album.views!),
                                    ].join('  •  '),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: album.tags.map((tag) {
                                  return TagChip(
                                    label: tag,
                                    onTap: () => context.push(
                                      '/search?q=${Uri.encodeComponent(tag)}',
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (album.description.trim().isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.synopsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          GestureDetector(
                            onLongPress: () =>
                                _copyText(context, album.description),
                            child: Text(
                              album.description,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _TabBarDelegate(
                    TabBar(
                      controller: _tabController,
                      tabs: [
                        Tab(text: l10n.tabChapters),
                        Tab(text: l10n.tabComments),
                      ],
                    ),
                    backgroundColor: theme.scaffoldBackgroundColor,
                  ),
                ),
              ];
            },
            body: TabBarView(
              controller: _tabController,
              children: [
                _ChaptersTab(
                  album: album,
                  progressList: progressList,
                  ascending: _chapterAscending,
                  onToggleSort: _toggleChapterSort,
                ),
                CommentListWidget(albumId: album.albumId),
              ],
            ),
          );
        },
        loading: () => const AppLoadingIndicator(size: 28),
        error: (e, _) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(albumDetailProvider(widget.albumId));
            ref.invalidate(albumProgressProvider(widget.albumId));
          },
          child: ErrorPlaceholder(
            message: mapErrorToUserMessage(e, l10n),
            onRetry: () {
              ref.invalidate(albumDetailProvider(widget.albumId));
              ref.invalidate(albumProgressProvider(widget.albumId));
            },
            retryLabel: l10n.actionRetry,
          ),
        ),
      ),
      bottomNavigationBar: albumAsync.maybeWhen(
        data: (album) {
          final progressList = progressAsync.valueOrNull ?? [];
          final photoId = _resumePhotoId(album.episodes, progressList);
          if (photoId == null || photoId.isEmpty) {
            return const SizedBox.shrink();
          }
          return SafeArea(
            top: false,
            child: MaxWidthCenter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    onPressed: () => context.push(
                      '/reader/$photoId',
                      extra: ReaderInitialData(
                        album: album,
                        progressList: progressList,
                      ),
                    ),
                    child: Text(l10n.readNow),
                  ),
                ),
              ),
            ),
          );
        },
        orElse: () => const SizedBox.shrink(),
      ),
      floatingActionButton: albumAsync.maybeWhen(
        data: (album) {
          final isFavorite =
              favoriteStatusAsync.valueOrNull ?? album.isFavorite;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (_showScrollToTop)
                FloatingActionButton.small(
                  heroTag: 'album_scroll_top_${widget.albumId}',
                  backgroundColor: theme.colorScheme.surfaceContainerHigh,
                  foregroundColor: theme.colorScheme.onSurface,
                  onPressed: () => _outerScrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  ),
                  child: const Icon(Icons.arrow_upward),
                ),
              if (_showScrollToTop) const SizedBox(height: 8),
              FloatingActionButton.small(
                heroTag: 'album_favorite_${widget.albumId}',
                backgroundColor: theme.colorScheme.surfaceContainerHigh,
                onPressed: () => toggleFavoriteAction(
                  context,
                  ref,
                  albumId: album.albumId,
                  item: AlbumItem(
                    albumId: album.albumId,
                    title: album.title,
                    tags: album.tags,
                    coverUrl:
                        album.coverUrl ??
                        ref.read(apiRepositoryProvider).coverUrl(album.albumId),
                  ),
                ),
                child: AnimatedFavoriteButton(
                  isFavorite: isFavorite,
                  onPressed: null,
                  size: 24,
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          );
        },
        orElse: () => const SizedBox.shrink(),
      ),
    );
  }
}

class _ChaptersTab extends StatelessWidget {
  final AlbumDetail album;
  final List<ReadingProgress> progressList;
  final bool ascending;
  final VoidCallback onToggleSort;

  const _ChaptersTab({
    required this.album,
    required this.progressList,
    required this.ascending,
    required this.onToggleSort,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final episodes = album.episodes;
    final ordered = episodes.asMap().entries.toList();
    final displayList = ascending ? ordered : ordered.reversed.toList();

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          sliver: SliverToBoxAdapter(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  l10n.chaptersTitle(episodes.length),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (episodes.length > 1)
                  TextButton.icon(
                    onPressed: onToggleSort,
                    icon: Icon(
                      ascending ? Icons.arrow_downward : Icons.arrow_upward,
                      size: 18,
                    ),
                    label: Text(
                      ascending
                          ? l10n.chaptersSortAscending
                          : l10n.chaptersSortDescending,
                    ),
                  ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate((context, displayIndex) {
              final entry = displayList[displayIndex];
              final chapterNumber = entry.key + 1;
              final ep = entry.value;
              final photoId = _stringValue(ep['photo_id']);
              final title = _stringValue(ep['title']).isNotEmpty
                  ? _stringValue(ep['title'])
                  : l10n.chapterTitle(chapterNumber);
              final progress = _findProgress(progressList, photoId);
              final percent = _progressPercent(progress);

              final fillAlpha = theme.brightness == Brightness.dark
                  ? 0.18
                  : 0.12;
              final statusColor = percent != null
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant;

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    if (percent != null)
                      Positioned.fill(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: percent / 100,
                            child: Container(
                              color: theme.colorScheme.primary.withValues(
                                alpha: fillAlpha,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ListTile(
                      leading: CircleAvatar(
                        backgroundColor: theme.colorScheme.surfaceContainerHigh,
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        child: Text('$chapterNumber'),
                      ),
                      title: Text(title),
                      trailing: Text(
                        _chapterStatusText(progress, percent, l10n),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: statusColor,
                        ),
                      ),
                      onTap: () => context.push(
                        '/reader/$photoId',
                        extra: ReaderInitialData(
                          album: album,
                          progressList: progressList,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }, childCount: episodes.length),
          ),
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 80)),
      ],
    );
  }

  String _stringValue(dynamic value) => value == null ? '' : value.toString();

  ReadingProgress? _findProgress(
    List<ReadingProgress> progressList,
    String photoId,
  ) {
    for (final p in progressList) {
      if (p.photoId == photoId) return p;
    }
    return null;
  }

  int? _progressPercent(ReadingProgress? progress) {
    if (progress == null) return null;
    if (progress.isFinished) return 100;
    final pageCount = progress.pageCount;
    if (pageCount != null && pageCount > 0) {
      return ((progress.imageIndex + 1) / pageCount * 100).round().clamp(0, 99);
    }
    return null;
  }

  String _chapterStatusText(
    ReadingProgress? progress,
    int? percent,
    AppLocalizations l10n,
  ) {
    if (progress == null) return l10n.chapterUnread;
    if (progress.isFinished) return l10n.badgeFinished;
    if (percent != null) return l10n.badgePercent(percent);
    return l10n.chapterReading;
  }
}

class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color backgroundColor;

  _TabBarDelegate(this.tabBar, {required this.backgroundColor});

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(color: backgroundColor, child: tabBar);
  }

  @override
  bool shouldRebuild(covariant _TabBarDelegate oldDelegate) =>
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.tabBar != tabBar;
}
