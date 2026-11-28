import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:jm_manga/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_shadows.dart';
import '../providers/account_provider.dart';
import '../providers/album_providers.dart';
import '../providers/app_sync_provider.dart';
import '../providers/app_update_provider.dart';
import '../providers/library_signal_provider.dart';
import '../utils/platform_utils.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'rankings_screen.dart';
import 'settings_screen.dart';

class MainScreen extends ConsumerStatefulWidget {
  final int initialIndex;
  final int libraryTab;

  const MainScreen({super.key, this.initialIndex = 0, this.libraryTab = 0});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen> {
  final GlobalKey _indexedStackKey = GlobalKey();
  late int _currentIndex;
  late final Set<int> _loadedIndexes;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _loadedIndexes = {_currentIndex};
    _initUpdateCheck();
  }

  void _initUpdateCheck() {
    if (isDesktopPlatform) return;
    unawaited(_checkForUpdates());
  }

  Future<void> _checkForUpdates() async {
    final packageInfo = await ref.read(packageInfoProvider.future);
    if (!mounted) return;
    final notifier = ref.read(appUpdateProvider.notifier);
    notifier.setCurrentVersion(packageInfo.version);
    await notifier.checkForUpdates(silent: true);
  }

  @override
  void didUpdateWidget(covariant MainScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialIndex != oldWidget.initialIndex &&
        widget.initialIndex != _currentIndex) {
      setState(() {
        _currentIndex = widget.initialIndex;
        _loadedIndexes.add(_currentIndex);
      });
    }
  }

  String _uriForTab(int index) {
    return switch (index) {
      0 => '/?tab=home',
      1 => '/?tab=rankings',
      2 => '/?tab=library',
      3 => '/?tab=settings',
      _ => '/',
    };
  }

  void _onTap(int index) {
    setState(() {
      _currentIndex = index;
      _loadedIndexes.add(index);
    });
    if (index == 2) {
      ref.read(librarySignalProvider.notifier).state++;
    }
    GoRouter.maybeOf(context)?.go(_uriForTab(index));
  }

  Future<bool> _confirmExit() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.exitAppTitle),
        content: Text(l10n.exitAppBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.actionExit),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    ref.listen(selectedAccountProvider, (previous, next) {
      if (next == null || next.isAnonymous) return;
      final syncMap = ref.read(lastAccountSwitchSyncProvider);
      final lastSync = syncMap[next.id];
      final now = DateTime.now();
      if (lastSync != null && now.difference(lastSync).inSeconds < 60) return;
      ref.read(lastAccountSwitchSyncProvider.notifier).state = {
        ...syncMap,
        next.id: now,
      };
      unawaited(
        ref
            .read(favoritesProvider.notifier)
            .sync()
            .catchError((_) => {'synced': false}),
      );
    });

    final pages = <Widget>[
      _loadedIndexes.contains(0) ? const HomeScreen() : const SizedBox.shrink(),
      _loadedIndexes.contains(1)
          ? const RankingsScreen()
          : const SizedBox.shrink(),
      _loadedIndexes.contains(2)
          ? LibraryScreen(initialTab: widget.libraryTab)
          : const SizedBox.shrink(),
      _loadedIndexes.contains(3)
          ? const SettingsScreen()
          : const SizedBox.shrink(),
    ];

    final indexedStack = IndexedStack(
      key: _indexedStackKey,
      index: _currentIndex,
      children: pages,
    );

    final isWide = MediaQuery.sizeOf(context).width >= 840;

    final scaffold = Scaffold(
      body: isWide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _currentIndex,
                  onDestinationSelected: _onTap,
                  labelType: NavigationRailLabelType.all,
                  useIndicator: false,
                  destinations: [
                    for (final (index, item) in [
                      (Icons.home_outlined, Icons.home, l10n.navHome),
                      (
                        Icons.trending_up_outlined,
                        Icons.trending_up,
                        l10n.navRankings,
                      ),
                      (
                        Icons.library_books_outlined,
                        Icons.library_books,
                        l10n.navLibrary,
                      ),
                      (
                        Icons.settings_outlined,
                        Icons.settings,
                        l10n.navSettings,
                      ),
                    ].indexed)
                      NavigationRailDestination(
                        icon: _AnimatedNavIcon(
                          outlinedIcon: item.$1,
                          filledIcon: item.$2,
                          selected: _currentIndex == index,
                        ),
                        label: _AnimatedNavLabel(
                          text: item.$3,
                          selected: _currentIndex == index,
                        ),
                      ),
                  ],
                ),
                const VerticalDivider(thickness: 1, width: 1),
                Expanded(child: indexedStack),
              ],
            )
          : indexedStack,
      bottomNavigationBar: isWide
          ? null
          : Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                boxShadow: AppShadows.bottomBar,
              ),
              child: BottomNavigationBar(
                currentIndex: _currentIndex,
                onTap: _onTap,
                type: BottomNavigationBarType.fixed,
                items: [
                  BottomNavigationBarItem(
                    icon: const Icon(Icons.home_outlined),
                    activeIcon: const Icon(Icons.home),
                    label: l10n.navHome,
                  ),
                  BottomNavigationBarItem(
                    icon: const Icon(Icons.trending_up_outlined),
                    activeIcon: const Icon(Icons.trending_up),
                    label: l10n.navRankings,
                  ),
                  BottomNavigationBarItem(
                    icon: const Icon(Icons.library_books_outlined),
                    activeIcon: const Icon(Icons.library_books),
                    label: l10n.navLibrary,
                  ),
                  BottomNavigationBarItem(
                    icon: const Icon(Icons.settings_outlined),
                    activeIcon: const Icon(Icons.settings),
                    label: l10n.navSettings,
                  ),
                ],
              ),
            ),
    );

    if (isDesktopPlatform) {
      return scaffold;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldExit = await _confirmExit();
        if (shouldExit && mounted) {
          await SystemNavigator.pop();
        }
      },
      child: scaffold,
    );
  }
}

class _AnimatedNavIcon extends StatelessWidget {
  final IconData outlinedIcon;
  final IconData filledIcon;
  final bool selected;

  const _AnimatedNavIcon({
    required this.outlinedIcon,
    required this.filledIcon,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Icon(
        selected ? filledIcon : outlinedIcon,
        key: ValueKey(selected),
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
    );
  }
}

class _AnimatedNavLabel extends StatelessWidget {
  final String text;
  final bool selected;

  const _AnimatedNavLabel({required this.text, required this.selected});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = theme.textTheme.labelMedium ?? const TextStyle();
    return AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 200),
      style: base.copyWith(
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      child: Text(text),
    );
  }
}
