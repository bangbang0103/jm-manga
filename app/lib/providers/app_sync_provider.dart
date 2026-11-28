import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 按账号记录上一次“切换账号后自动同步收藏”的时间，用于防抖。
final lastAccountSwitchSyncProvider = StateProvider<Map<String, DateTime>>(
  (ref) => const {},
);
