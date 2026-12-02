import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jm_manga/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_shadows.dart';
import '../../models/album.dart';
import '../../providers/config_provider.dart';
import '../../utils/favorite_action.dart';
import '../../widgets/animated_favorite_button.dart';

/// 阅读器的覆盖工具层：顶部标题栏、底部进度/章节切换栏与收藏按钮。
class ReaderToolbar extends ConsumerStatefulWidget {
  final bool visible;
  final String title;
  final int currentIndex;
  final int pageCount;
  final bool hasFinished;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final AlbumDetail album;
  final bool isFavorite;
  final ReaderMode readerMode;
  final VoidCallback onToggleReaderMode;
  final void Function(int index, {bool hideToolbar}) onJumpToPage;

  const ReaderToolbar({
    super.key,
    required this.visible,
    required this.title,
    required this.currentIndex,
    required this.pageCount,
    required this.hasFinished,
    required this.hasPrevious,
    required this.hasNext,
    required this.onPrevious,
    required this.onNext,
    required this.album,
    required this.isFavorite,
    required this.readerMode,
    required this.onToggleReaderMode,
    required this.onJumpToPage,
  });

  @override
  ConsumerState<ReaderToolbar> createState() => _ReaderToolbarState();
}

class _ReaderToolbarState extends ConsumerState<ReaderToolbar> {
  double? _draggingValue;
  double? _dragStartY;
  bool _dragCancelled = false;

  @override
  void didUpdateWidget(covariant ReaderToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible || widget.pageCount != oldWidget.pageCount) {
      _draggingValue = null;
      _dragStartY = null;
      _dragCancelled = false;
    }
  }

  Future<void> _openJumpDialog(int currentDisplayPage) async {
    if (widget.pageCount <= 1) return;
    final target = await showDialog<int>(
      context: context,
      builder: (_) => _JumpToPageDialog(
        currentPage: currentDisplayPage,
        pageCount: widget.pageCount,
      ),
    );
    if (!mounted || target == null) return;
    widget.onJumpToPage(target, hideToolbar: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final showToolbar = widget.visible;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hasSlider = widget.pageCount > 1;
    final maxIndex = hasSlider ? widget.pageCount - 1 : 0;
    final effectiveIndex = (_draggingValue?.round() ?? widget.currentIndex)
        .clamp(0, maxIndex)
        .toInt();
    final displayPage = widget.pageCount <= 0 ? 0 : effectiveIndex + 1;
    final sliderValue = (_draggingValue ?? widget.currentIndex.toDouble())
        .clamp(0.0, maxIndex.toDouble())
        .toDouble();

    return Stack(
      children: [
        if (showToolbar)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AppBar(
              backgroundColor: theme.colorScheme.surface.withValues(alpha: 0.9),
              elevation: 2,
              shadowColor: Colors.black.withValues(alpha: 0.08),
              surfaceTintColor: Colors.transparent,
              title: Text(widget.title),
              actions: [
                IconButton(
                  icon: Icon(
                    widget.readerMode == ReaderMode.paged
                        ? Icons.view_agenda_outlined
                        : Icons.auto_stories_outlined,
                  ),
                  tooltip: widget.readerMode == ReaderMode.paged
                      ? l10n.readerModeScroll
                      : l10n.readerModePaged,
                  onPressed: widget.onToggleReaderMode,
                ),
              ],
            ),
          ),
        if (showToolbar)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.9),
                boxShadow: AppShadows.bottomBar,
              ),
              padding: EdgeInsets.fromLTRB(16, hasSlider ? 8 : 16, 16, 16),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasSlider)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Listener(
                          onPointerDown: (event) {
                            _dragStartY = event.position.dy;
                            _dragCancelled = false;
                          },
                          onPointerMove: (event) {
                            if (_draggingValue == null || _dragStartY == null) {
                              return;
                            }
                            final cancelled =
                                (_dragStartY! - event.position.dy) > 48;
                            if (cancelled != _dragCancelled) {
                              setState(() => _dragCancelled = cancelled);
                            }
                          },
                          onPointerUp: (_) => _dragStartY = null,
                          onPointerCancel: (_) => _dragStartY = null,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              tickMarkShape: SliderTickMarkShape.noTickMark,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 16,
                              ),
                            ),
                            child: Slider(
                              min: 0,
                              max: maxIndex.toDouble(),
                              divisions: maxIndex,
                              value: sliderValue,
                              onChanged: (value) =>
                                  setState(() => _draggingValue = value),
                              onChangeEnd: (value) {
                                final target = value
                                    .round()
                                    .clamp(0, maxIndex)
                                    .toInt();
                                final wasCancelled = _dragCancelled;
                                setState(() {
                                  _draggingValue = null;
                                  _dragCancelled = false;
                                  _dragStartY = null;
                                });
                                if (!wasCancelled) {
                                  widget.onJumpToPage(
                                    target,
                                    hideToolbar: false,
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        SizedBox(
                          width: 48,
                          child: widget.hasPrevious
                              ? IconButton(
                                  icon: const Icon(Icons.skip_previous),
                                  onPressed: widget.onPrevious,
                                )
                              : null,
                        ),
                        Expanded(
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: hasSlider
                                          ? () => _openJumpDialog(displayPage)
                                          : null,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: hasSlider
                                            ? BoxDecoration(
                                                color: theme
                                                    .colorScheme
                                                    .surfaceContainerHighest
                                                    .withValues(alpha: 0.7),
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                              )
                                            : null,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Flexible(
                                              child: Text(
                                                l10n.pageCounter(
                                                  displayPage,
                                                  widget.pageCount,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (hasSlider) ...[
                                              const SizedBox(width: 4),
                                              Icon(
                                                Icons.unfold_more_rounded,
                                                size: 16,
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (widget.hasFinished) ...[
                                  const SizedBox(width: 8),
                                  Chip(
                                    label: Text(l10n.finishedBadge),
                                    backgroundColor:
                                        theme.colorScheme.surfaceContainerHigh,
                                    side: BorderSide.none,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    labelStyle: theme.textTheme.labelLarge,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: widget.hasNext
                              ? IconButton(
                                  icon: const Icon(Icons.skip_next),
                                  onPressed: widget.onNext,
                                )
                              : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (showToolbar && _draggingValue != null)
          Positioned(
            bottom: 152 + bottomInset,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: _dragCancelled
                        ? theme.colorScheme.errorContainer
                        : theme.colorScheme.inverseSurface.withValues(
                            alpha: 0.9,
                          ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: AppShadows.bottomBar,
                  ),
                  child: Text(
                    _dragCancelled
                        ? l10n.jumpToPageCancelHint
                        : l10n.pageCounter(displayPage, widget.pageCount),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: _dragCancelled
                          ? theme.colorScheme.onErrorContainer
                          : theme.colorScheme.onInverseSurface,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (showToolbar)
          Positioned(
            bottom: (hasSlider ? 136 : 96) + bottomInset,
            right: 16,
            child: FloatingActionButton.small(
              heroTag: 'reader_favorite',
              backgroundColor: theme.colorScheme.surfaceContainerHigh
                  .withValues(alpha: 0.95),
              onPressed: () => toggleFavoriteAction(
                context,
                ref,
                albumId: widget.album.albumId,
                item: AlbumItem(
                  albumId: widget.album.albumId,
                  title: widget.album.title,
                  tags: const [],
                  coverUrl: widget.album.coverUrl,
                ),
              ),
              child: AnimatedFavoriteButton(
                isFavorite: widget.isFavorite,
                onPressed: null,
                size: 24,
                padding: EdgeInsets.zero,
              ),
            ),
          ),
      ],
    );
  }
}

class _JumpToPageDialog extends StatefulWidget {
  final int currentPage;
  final int pageCount;

  const _JumpToPageDialog({
    required this.currentPage,
    required this.pageCount,
  });

  @override
  State<_JumpToPageDialog> createState() => _JumpToPageDialogState();
}

class _JumpToPageDialogState extends State<_JumpToPageDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final initialText = '${widget.currentPage}';
    _controller = TextEditingController(text: initialText)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: initialText.length,
      );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < 1 || parsed > widget.pageCount) {
      setState(() {
        _errorText = AppLocalizations.of(
          context,
        )!.jumpToPageInvalid(widget.pageCount);
      });
      return;
    }
    Navigator.of(context).pop(parsed - 1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.jumpToPageTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          hintText: l10n.jumpToPageHint(widget.pageCount),
          errorText: _errorText,
        ),
        onChanged: (_) {
          if (_errorText != null) {
            setState(() => _errorText = null);
          }
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.actionJump)),
      ],
    );
  }
}
