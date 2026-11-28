import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../utils/secure_storage.dart';

final deviceIdProvider = StateNotifierProvider<DeviceIdNotifier, String?>((
  ref,
) {
  return DeviceIdNotifier();
});

class DeviceIdNotifier extends StateNotifier<String?> {
  static const _key = 'jm_manga_device_id';

  DeviceIdNotifier() : super(null) {
    _load();
  }

  Future<void> _load() async {
    final result = await SecureStorage.readChecked(_key);
    if (!mounted) return;
    if (!result.ok) {
      // 存储读取报错时不覆盖已有设备 ID，防止匿名收藏/进度与原 ownerKey 失联。
      return;
    }
    final existing = result.value;
    if (existing != null && existing.isNotEmpty) {
      state = existing;
      return;
    }

    final generated = const Uuid().v4();
    await SecureStorage.write(_key, generated);
    if (!mounted) return;
    state = generated;
  }
}
