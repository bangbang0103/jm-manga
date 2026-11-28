import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../providers/repository_provider.dart';
import 'error_mapper.dart';
import 'top_toast.dart';

String? _filenameFromUrl(String url) {
  try {
    final uri = Uri.parse(url);
    final name = p.basename(uri.path);
    if (name.isNotEmpty && name != '.' && name != '..') {
      return name;
    }
  } catch (_) {
    // ignore
  }
  return null;
}

@visibleForTesting
String sanitizeImageBaseName(String raw) {
  final base = p.basenameWithoutExtension(raw);
  final cleaned = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'image';
  }
  return cleaned;
}

@visibleForTesting
String extensionForImageBytes(Uint8List bytes, String fallbackName) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return '.jpg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return '.png';
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return '.gif';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return '.webp';
  }
  final ext = p.extension(fallbackName).toLowerCase();
  if (ext == '.jpg' || ext == '.jpeg' || ext == '.png' || ext == '.gif' || ext == '.webp') {
    return ext;
  }
  return '.jpg';
}

Rect shareOriginRectForContext(BuildContext context) {
  final renderObject = context.findRenderObject();
  if (renderObject is RenderBox &&
      renderObject.hasSize &&
      renderObject.size.width > 0 &&
      renderObject.size.height > 0) {
    final origin = renderObject.localToGlobal(Offset.zero);
    return origin & renderObject.size;
  }
  return const Rect.fromLTWH(0, 0, 1, 1);
}

Future<void> downloadAndShareImage(
  BuildContext context,
  WidgetRef ref, {
  required String url,
  String? fallbackName,
  Rect? sharePositionOrigin,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final originRect = sharePositionOrigin ?? shareOriginRectForContext(context);
  if (context.mounted) {
    TopToast.show(context, l10n.imageDownloadStarted);
  }

  try {
    final repo = ref.read(apiRepositoryProvider);
    final bytes = await repo.downloadImage(url);
    if (bytes.isEmpty) {
      throw StateError('empty image bytes');
    }

    final tempDir = await getTemporaryDirectory();
    final shareDir = Directory('${tempDir.path}/jm_shares');
    if (await shareDir.exists()) {
      try {
        await shareDir.delete(recursive: true);
      } catch (_) {}
    }
    await shareDir.create(recursive: true);

    final rawName = _filenameFromUrl(url) ?? fallbackName ?? 'image.jpg';
    final baseName = sanitizeImageBaseName(rawName);
    final ext = extensionForImageBytes(bytes, rawName);
    final file = File(
      '${shareDir.path}/${baseName}_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await file.writeAsBytes(bytes, flush: true);

    if (!context.mounted) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        sharePositionOrigin: originRect,
      ),
    );
  } catch (e) {
    if (context.mounted) {
      TopToast.show(
        context,
        mapErrorToUserMessage(e, l10n),
        type: TopToastType.error,
      );
    }
  }
}

void showImageDownloadSheet(
  BuildContext context,
  WidgetRef ref, {
  required String url,
  String? fallbackName,
}) {
  final l10n = AppLocalizations.of(context)!;
  final originRect = shareOriginRectForContext(context);
  showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.download),
            title: Text(l10n.imageDownload),
            onTap: () {
              Navigator.of(sheetContext).pop();
              downloadAndShareImage(
                context,
                ref,
                url: url,
                fallbackName: fallbackName,
                sharePositionOrigin: originRect,
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.close),
            title: Text(l10n.actionCancel),
            onTap: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      ),
    ),
  );
}
