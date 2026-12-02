import 'package:flutter/material.dart';

import '../../widgets/loading_indicator.dart';
import '../../widgets/zoomable_viewer.dart';

/// 点击翻页模式的单页阅读视图。
///
/// - PageView 每屏一页，图片 `BoxFit.contain`（横屏自然按高度适配）。
/// - 未放大时，点击左/右 30% 区域翻上一页/下一页（LTR），中间区域呼出/隐藏工具栏。
/// - 支持双指捏合缩放与双击定点放大/还原；放大后锁定水平翻页改为平移查看细节。
/// - 保留左右滑动手势与长按下载。
/// 进度页码即 image_index，由父级通过 [onPageChanged] 维护；外部页码变化
/// （如阅读进度恢复、模式切换）通过 [targetIndex] 驱动跳页。
class PagedReaderView extends StatefulWidget {
  final List<String> imageUrls;
  final int targetIndex;
  final ImageProvider Function(String url) imageProviderFor;
  final ValueChanged<int> onPageChanged;
  final void Function(String url, int index) onLongPressPage;
  final VoidCallback onToggleToolbar;
  final VoidCallback onClearBackoff;
  final VoidCallback? onReachStartBoundary;
  final VoidCallback? onReachEndBoundary;
  final String loadingMessage;
  final String failedMessage;

  const PagedReaderView({
    super.key,
    required this.imageUrls,
    required this.targetIndex,
    required this.imageProviderFor,
    required this.onPageChanged,
    required this.onLongPressPage,
    required this.onToggleToolbar,
    required this.onClearBackoff,
    this.onReachStartBoundary,
    this.onReachEndBoundary,
    required this.loadingMessage,
    required this.failedMessage,
  });

  @override
  State<PagedReaderView> createState() => _PagedReaderViewState();
}

class _PagedReaderViewState extends State<PagedReaderView> {
  late final PageController _controller;
  late int _currentPage;
  final Map<String, int> _retryCounts = {};
  final Map<int, TransformationController> _zoomControllers = {};
  bool _isCurrentPageZoomed = false;
  int? _animationTarget;
  double _overscrollAccumulator = 0;
  bool _boundaryTriggered = false;
  bool _suppressPageChanged = false;

  @override
  void initState() {
    super.initState();
    _currentPage = _clampPage(widget.targetIndex);
    _controller = PageController(initialPage: _currentPage);
  }

  TransformationController _zoomControllerFor(int index) {
    return _zoomControllers.putIfAbsent(index, TransformationController.new);
  }

  void _resetZoomForPage(int index) {
    final controller = _zoomControllers[index];
    if (controller != null && !controller.value.isIdentity()) {
      controller.value = Matrix4.identity();
    }
  }

  /// 空章节时没有可显示页，统一按第 0 页处理（与滚动模式的空列表防御一致）。
  int _clampPage(int page) {
    if (widget.imageUrls.isEmpty) return 0;
    return page.clamp(0, widget.imageUrls.length - 1);
  }

  @override
  void didUpdateWidget(covariant PagedReaderView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.targetIndex != _currentPage && widget.imageUrls.isNotEmpty) {
      final target = _clampPage(widget.targetIndex);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        if (target == _currentPage) return;
        _resetZoomForPage(_currentPage);
        _currentPage = target;
        _isCurrentPageZoomed = false;
        _animationTarget = null;
        _suppressPageChanged = true;
        try {
          _controller.jumpToPage(target);
        } finally {
          _suppressPageChanged = false;
        }
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    for (final controller in _zoomControllers.values) {
      controller.dispose();
    }
    _zoomControllers.clear();
    _controller.dispose();
    super.dispose();
  }

  /// 点击翻页的基准页：动画进行中以动画目标为准，避免 150ms 动画内
  /// 连续点击仍基于旧页码计算而少翻一页。基准在页面落定（onPageChanged）
  /// 或外部跳页时清除。
  int get _tapBasePage => _animationTarget ?? _currentPage;

  void _goToPage(int page) {
    if (widget.imageUrls.isEmpty) return;
    final target = _clampPage(page);
    if (target == _tapBasePage) return;
    _animationTarget = target;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
  }

  void _handleTapUp(TapUpDetails details, double width) {
    if (_isCurrentPageZoomed) {
      widget.onToggleToolbar();
      return;
    }
    if (width <= 0) return;
    final fraction = details.localPosition.dx / width;
    if (fraction < 0.3) {
      if (widget.imageUrls.isEmpty) return;
      if (_tapBasePage <= 0) {
        widget.onReachStartBoundary?.call();
      } else {
        _goToPage(_tapBasePage - 1);
      }
    } else if (fraction > 0.7) {
      if (widget.imageUrls.isEmpty) return;
      if (_tapBasePage >= widget.imageUrls.length - 1) {
        widget.onReachEndBoundary?.call();
      } else {
        _goToPage(_tapBasePage + 1);
      }
    } else {
      widget.onToggleToolbar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          onTapUp: (details) => _handleTapUp(details, constraints.maxWidth),
          behavior: HitTestBehavior.opaque,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth != 0) return false;
              if (notification is ScrollStartNotification ||
                  notification is ScrollEndNotification) {
                _overscrollAccumulator = 0;
                _boundaryTriggered = false;
              } else if (notification is OverscrollNotification &&
                  !_boundaryTriggered &&
                  widget.imageUrls.isNotEmpty) {
                _overscrollAccumulator += notification.overscroll;
                if (_overscrollAccumulator < -48 && _currentPage <= 0) {
                  _boundaryTriggered = true;
                  widget.onReachStartBoundary?.call();
                } else if (_overscrollAccumulator > 48 &&
                    _currentPage >= widget.imageUrls.length - 1) {
                  _boundaryTriggered = true;
                  widget.onReachEndBoundary?.call();
                }
              } else if (notification is ScrollUpdateNotification &&
                  !_boundaryTriggered &&
                  widget.imageUrls.isNotEmpty) {
                if (notification.metrics.pixels <
                        notification.metrics.minScrollExtent - 48 &&
                    _currentPage <= 0) {
                  _boundaryTriggered = true;
                  widget.onReachStartBoundary?.call();
                } else if (notification.metrics.pixels >
                        notification.metrics.maxScrollExtent + 48 &&
                    _currentPage >= widget.imageUrls.length - 1) {
                  _boundaryTriggered = true;
                  widget.onReachEndBoundary?.call();
                }
              }
              return false;
            },
            child: PageView.builder(
            controller: _controller,
            physics: _isCurrentPageZoomed
                ? const NeverScrollableScrollPhysics()
                : null,
            itemCount: widget.imageUrls.length,
            onPageChanged: (index) {
              final previous = _currentPage;
              _currentPage = index;
              if (previous != index) {
                _resetZoomForPage(previous);
              }
              final zoomed =
                  _zoomControllerFor(index).value.getMaxScaleOnAxis() >
                  ZoomableViewer.zoomThreshold;
              if (zoomed != _isCurrentPageZoomed) {
                setState(() => _isCurrentPageZoomed = zoomed);
              }
              // 仅在到达预期目标页时才清除动画目标，避免连续快点跨越中间页时基准丢失。
              if (_animationTarget == index) {
                _animationTarget = null;
              }
              if (!_suppressPageChanged) {
                widget.onPageChanged(index);
              }
            },
            itemBuilder: (context, index) {
              final url = widget.imageUrls[index];
              final retryCount = _retryCounts[url] ?? 0;
              return ZoomableViewer(
                key: ValueKey('paged_zoom_$index'),
                controller: _zoomControllerFor(index),
                tapBehavior: HitTestBehavior.translucent,
                onZoomChanged: (zoomed) {
                  if (index == _currentPage &&
                      zoomed != _isCurrentPageZoomed) {
                    setState(() => _isCurrentPageZoomed = zoomed);
                  }
                },
                onLongPress: () => widget.onLongPressPage(url, index),
                child: SizedBox.expand(
                  child: Image(
                    key: ValueKey('paged_image_${url}_$retryCount'),
                    image: widget.imageProviderFor(url),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    frameBuilder:
                        (context, child, frame, wasSynchronouslyLoaded) {
                          if (wasSynchronouslyLoaded || frame != null) {
                            return child;
                          }
                          return ImagePlaceholder(
                            message: widget.loadingMessage,
                          );
                        },
                    errorBuilder: (_, _, _) => ImageErrorPlaceholder(
                      message: widget.failedMessage,
                      onRetry: () {
                        widget.onClearBackoff();
                        setState(() {
                          _retryCounts[url] = retryCount + 1;
                        });
                      },
                    ),
                  ),
                ),
              );
            },
          ),
          ),
        );
      },
    );
  }
}
