import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jm_manga/l10n/app_localizations.dart';
import '../widgets/max_width_center.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/app_logger.dart';
import '../utils/error_mapper.dart';
import '../utils/top_toast.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  final TextEditingController _searchController = TextEditingController();
  LogLevel? _filter;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Color _levelColor(LogLevel level, ColorScheme scheme) {
    return switch (level) {
      LogLevel.debug => scheme.primary,
      LogLevel.info => scheme.onSurface,
      LogLevel.warning => scheme.tertiary,
      LogLevel.error => scheme.error,
    };
  }

  bool _matchesSearch(LogEntry entry) {
    if (_searchQuery.isEmpty) return true;
    final query = _searchQuery.toLowerCase();
    return entry.message.toLowerCase().contains(query) ||
        (entry.error?.toString().toLowerCase().contains(query) ?? false) ||
        entry.formattedTime.toLowerCase().contains(query) ||
        entry.level.label.toLowerCase().contains(query);
  }

  Future<void> _export() async {
    final l10n = AppLocalizations.of(context)!;
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null ? box.localToGlobal(Offset.zero) & box.size : null;
    try {
      final path = await globalLogger.exportToTempFile();
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path)],
          subject: '${l10n.appTitle} - ${l10n.logsTitle}',
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (mounted) {
        TopToast.show(
          context,
          mapErrorToUserMessage(e, l10n),
          type: TopToastType.error,
        );
      }
    }
  }

  Future<void> _copyEntry(LogEntry entry) async {
    final buffer = StringBuffer()
      ..write('[${entry.formattedTime}] ')
      ..write('[${entry.level.label}] ')
      ..writeln(entry.message);
    if (entry.error != null) buffer.writeln(entry.error);
    if (entry.stackTrace != null) buffer.writeln(entry.stackTrace);
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (mounted) {
      TopToast.show(context, AppLocalizations.of(context)!.copiedToClipboard);
    }
  }

  void _showEntry(LogEntry entry) {
    final theme = Theme.of(context);
    final color = _levelColor(entry.level, theme.colorScheme);
    showDialog(
      context: context,
      builder: (context) {
        final l10n = AppLocalizations.of(context)!;
        return AlertDialog(
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  entry.level.short,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.formattedTime,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: SelectableText(
              [
                entry.message,
                if (entry.error != null) '${l10n.logLevelError}: ${entry.error}',
                if (entry.stackTrace != null) entry.stackTrace.toString(),
              ].join('\n\n'),
              style: theme.textTheme.bodyMedium,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.actionCancel),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                _copyEntry(entry);
              },
              child: Text(l10n.actionCopy),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ListenableBuilder(
      listenable: globalLogger,
      builder: (context, _) {
        final allEntries = globalLogger.entries;
        final filtered = _filter == null
            ? allEntries
            : allEntries.where((e) => e.level.index >= _filter!.index).toList();
        final entries = filtered
            .where(_matchesSearch)
            .toList()
            .reversed
            .toList();

        return Scaffold(
          appBar: AppBar(
            title: Text(l10n.logsTitle),
            actions: [
              IconButton(
                icon: const Icon(Icons.share),
                tooltip: l10n.logsExport,
                onPressed: allEntries.isEmpty ? null : _export,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: l10n.logsClear,
                onPressed: allEntries.isEmpty
                    ? null
                    : () => globalLogger.clear(),
              ),
            ],
          ),
          body: MaxWidthCenter(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: l10n.logsSearchHint,
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                        ),
                        onChanged: (value) =>
                            setState(() => _searchQuery = value),
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _FilterChip(
                              label: l10n.logsAllLevels,
                              selected: _filter == null,
                              onSelected: (_) => setState(() => _filter = null),
                            ),
                            ...LogLevel.values.map((level) {
                              return Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: _FilterChip(
                                  label: level.label,
                                  selected: _filter == level,
                                  color: _levelColor(level, theme.colorScheme),
                                  onSelected: (_) =>
                                      setState(() => _filter = level),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            l10n.logsEmpty,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.only(
                            left: 16,
                            right: 16,
                            bottom: 24,
                          ),
                          itemCount: entries.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            final color = _levelColor(
                              entry.level,
                              theme.colorScheme,
                            );
                            return InkWell(
                              onTap: () => _showEntry(entry),
                              onLongPress: () => _copyEntry(entry),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: color.withValues(
                                              alpha: 0.12,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            entry.level.short,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: color,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          entry.formattedTime,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      entry.message,
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                    if (entry.error != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          entry.error.toString(),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme.colorScheme.error,
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color? color;
  final ValueChanged<bool> onSelected;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = color ?? theme.colorScheme.onSurface;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
      labelStyle: theme.textTheme.labelLarge?.copyWith(
        color: selected ? theme.colorScheme.onPrimary : foreground,
        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
      ),
      selectedColor: theme.colorScheme.primary,
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide.none,
      showCheckmark: false,
    );
  }
}
