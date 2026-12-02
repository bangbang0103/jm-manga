import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'jm_image_service_core.dart';

class JmDecodedImageProvider extends ImageProvider<JmDecodedImageProvider> {
  final String url;
  final JmImageService service;
  final double scale;
  final int priority;
  final bool cancellable;

  const JmDecodedImageProvider({
    required this.url,
    required this.service,
    this.scale = 1.0,
    this.priority = JmImageService.priorityHigh,
    this.cancellable = false,
  });

  @override
  Future<JmDecodedImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<JmDecodedImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    JmDecodedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => [
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<JmDecodedImageProvider>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    JmDecodedImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await key.service.loadDecodedBytes(
      key.url,
      priority: key.priority,
      cancellable: key.cancellable,
    );
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  // priority 与 cancellable 仅用于本次调度，不参与 ImageCache key 判等，
  // 从而保证预加载命中的图片可被正式展示组件直接复用缓存。
  @override
  bool operator ==(Object other) {
    return other is JmDecodedImageProvider &&
        other.url == url &&
        other.scale == scale &&
        identical(other.service, service);
  }

  @override
  int get hashCode => Object.hash(url, scale, identityHashCode(service));
}
