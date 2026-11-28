import 'package:flutter/material.dart';

/// 支持双指捏合缩放、平移与双击定点放大/还原的通用图片浏览容器。
///
/// 未放大时（缩放比例 <= [zoomThreshold]）关闭平移手势，
/// 让外层 `ListView` 或 `PageView` 正常接管单指滑动与翻页；
/// 放大后开启平移，并通过 [onZoomChanged] 通知外层锁定冲突的滚动物理。
class ZoomableViewer extends StatefulWidget {
  /// 判定是否处于放大状态的缩放阈值，避免浮点误差导致误锁滑动。
  static const double zoomThreshold = 1.01;

  final Widget child;
  final TransformationController? controller;
  final double minScale;
  final double maxScale;
  final double doubleTapScale;
  final Duration animationDuration;
  final GestureTapUpCallback? onTapUp;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onZoomChanged;
  final HitTestBehavior tapBehavior;
  final EdgeInsets boundaryMargin;
  final Clip clipBehavior;

  const ZoomableViewer({
    super.key,
    required this.child,
    this.controller,
    this.minScale = 1.0,
    this.maxScale = 4.0,
    this.doubleTapScale = 2.5,
    this.animationDuration = const Duration(milliseconds: 220),
    this.onTapUp,
    this.onLongPress,
    this.onZoomChanged,
    this.tapBehavior = HitTestBehavior.translucent,
    this.boundaryMargin = EdgeInsets.zero,
    this.clipBehavior = Clip.hardEdge,
  });

  /// 计算以 [focalPoint] 为中心放大到 [targetScale] 后的变换矩阵，
  /// 并把平移量限制在视口边界内，避免出现留白黑边。
  @visibleForTesting
  static Matrix4 buildDoubleTapZoomMatrix({
    required Size viewportSize,
    required Offset focalPoint,
    required double targetScale,
  }) {
    if (viewportSize.isEmpty ||
        !viewportSize.width.isFinite ||
        !viewportSize.height.isFinite ||
        targetScale <= 1.0) {
      return Matrix4.identity();
    }

    final minDx = viewportSize.width * (1.0 - targetScale);
    final minDy = viewportSize.height * (1.0 - targetScale);
    final dx = (focalPoint.dx * (1.0 - targetScale)).clamp(minDx, 0.0);
    final dy = (focalPoint.dy * (1.0 - targetScale)).clamp(minDy, 0.0);

    return Matrix4.identity()
      ..translateByDouble(dx, dy, 0.0, 1.0)
      ..scaleByDouble(targetScale, targetScale, 1.0, 1.0);
  }

  @override
  State<ZoomableViewer> createState() => _ZoomableViewerState();
}

class _ZoomableViewerState extends State<ZoomableViewer>
    with SingleTickerProviderStateMixin {
  late TransformationController _controller;
  late bool _ownsController;
  late final AnimationController _animationController;
  Animation<Matrix4>? _matrixAnimation;
  Offset? _doubleTapLocalPosition;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TransformationController();
    _isZoomed = _controller.value.getMaxScaleOnAxis() > ZoomableViewer.zoomThreshold;
    _controller.addListener(_handleTransformationChanged);
    _animationController = AnimationController(
      vsync: this,
      duration: widget.animationDuration,
    )..addListener(_handleAnimationTick);
  }

  @override
  void didUpdateWidget(covariant ZoomableViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animationDuration != oldWidget.animationDuration) {
      _animationController.duration = widget.animationDuration;
    }
    if (widget.controller != oldWidget.controller) {
      _controller.removeListener(_handleTransformationChanged);
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? TransformationController();
      _controller.addListener(_handleTransformationChanged);
      _syncZoomState();
    }
  }

  @override
  void dispose() {
    _animationController
      ..removeListener(_handleAnimationTick)
      ..dispose();
    _controller.removeListener(_handleTransformationChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _handleAnimationTick() {
    final animation = _matrixAnimation;
    if (animation != null) {
      _controller.value = animation.value;
    }
  }

  void _stopAnimation() {
    if (_animationController.isAnimating) {
      _animationController.stop();
    }
    _matrixAnimation = null;
  }

  void _handleTransformationChanged() {
    _syncZoomState();
  }

  void _syncZoomState() {
    final nextZoomed =
        _controller.value.getMaxScaleOnAxis() > ZoomableViewer.zoomThreshold;
    if (nextZoomed == _isZoomed) return;
    if (mounted) {
      setState(() {
        _isZoomed = nextZoomed;
      });
    } else {
      _isZoomed = nextZoomed;
    }
    widget.onZoomChanged?.call(nextZoomed);
  }

  void _animateTo(Matrix4 target) {
    _stopAnimation();
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.animationDuration == Duration.zero) {
      _controller.value = target;
      return;
    }
    _matrixAnimation = Matrix4Tween(
      begin: _controller.value.clone(),
      end: target,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeOutCubic,
      ),
    );
    _animationController.forward(from: 0.0);
  }

  void _handleDoubleTap(Size viewportSize) {
    final currentScale = _controller.value.getMaxScaleOnAxis();
    if (currentScale > ZoomableViewer.zoomThreshold) {
      _animateTo(Matrix4.identity());
      return;
    }
    final targetScale =
        widget.doubleTapScale.clamp(widget.minScale, widget.maxScale);
    final focalPoint =
        _doubleTapLocalPosition ??
        Offset(viewportSize.width / 2, viewportSize.height / 2);
    final target = ZoomableViewer.buildDoubleTapZoomMatrix(
      viewportSize: viewportSize,
      focalPoint: focalPoint,
      targetScale: targetScale,
    );
    _animateTo(target);
  }

  void _snapIfNearUnzoomed() {
    final currentScale = _controller.value.getMaxScaleOnAxis();
    if (currentScale <= 1.02 && !_controller.value.isIdentity()) {
      _controller.value = Matrix4.identity();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: widget.tapBehavior,
          onTapUp: widget.onTapUp,
          onDoubleTapDown: (details) =>
              _doubleTapLocalPosition = details.localPosition,
          onDoubleTap: () => _handleDoubleTap(constraints.biggest),
          onLongPress: widget.onLongPress,
          child: InteractiveViewer(
            transformationController: _controller,
            minScale: widget.minScale,
            maxScale: widget.maxScale,
            boundaryMargin: widget.boundaryMargin,
            clipBehavior: widget.clipBehavior,
            panEnabled: _isZoomed,
            scaleEnabled: true,
            onInteractionStart: (_) => _stopAnimation(),
            onInteractionEnd: (_) => _snapIfNearUnzoomed(),
            child: widget.child,
          ),
        );
      },
    );
  }
}
