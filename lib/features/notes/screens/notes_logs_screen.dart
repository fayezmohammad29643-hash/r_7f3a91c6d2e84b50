import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../services/note_log_service.dart';

/// Viewer and exporter for notes-feature diagnostics.
class NotesLogsScreen extends StatefulWidget {
  const NotesLogsScreen({super.key});

  @override
  State<NotesLogsScreen> createState() => _NotesLogsScreenState();
}

class _NotesLogsScreenState extends State<NotesLogsScreen> {
  final NoteLogService _logs = NoteLogService.instance;
  String _filter = 'all';
  String? _selectedSessionId;
  int? _selectedTraceId;
  String? _selectedErrorFingerprint;
  bool _isExporting = false;

  String _t(String ar, String en, bool isArabic) => isArabic ? ar : en;

  Future<void> _exportLogs(bool isArabic) async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      _logs.log(
        level: 'info',
        scope: 'diagnostics',
        event: 'log_export_requested',
        message: 'The notes diagnostic log was requested for export.',
      );
      final file = await _logs.exportToFile();
      await Share.shareXFiles(
        [XFile(file.path)],
        text: _t('سجل تشخيص قسم الملاحظات', 'Notes diagnostics log', isArabic),
      );
    } catch (error, stackTrace) {
      _logs.recordCaught(
        scope: 'notes_logs_screen',
        event: 'log_export_failed',
        message: 'Could not export the notes diagnostic log.',
        error: error,
        stackTrace: stackTrace,
        level: 'error',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_t('تعذر تجهيز ملف السجل للمشاركة.', 'Could not prepare the log file for sharing.', isArabic)),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _runHealthCheck(bool isArabic) async {
    await _logs.runHealthCheck();
    if (!mounted) return;
    final healthy = _logs.isStorageReady &&
        _logs.storageError == null &&
        _logs.pendingEntryCount == 0;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_t(
          healthy
              ? 'اجتاز مخزن التشخيص الفحص الذاتي.'
              : 'فشل الفحص الذاتي لمخزن التشخيص. راجع حالة التخزين والسجلات.',
          healthy
              ? 'Diagnostics storage passed its self-check.'
              : 'Diagnostics storage self-check failed. Review storage status and logs.',
          isArabic,
        )),
      ),
    );
  }

  Future<void> _clearLogs(bool isArabic) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_t('حذف السجل؟', 'Clear diagnostics?', isArabic)),
        content: Text(_t(
          'سيتم حذف جميع سجلات التشخيص المحفوظة على هذا الجهاز.',
          'All diagnostic entries stored on this device will be deleted.',
          isArabic,
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_t('إلغاء', 'Cancel', isArabic)),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_t('حذف', 'Clear', isArabic)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _logs.clear();
    _selectedSessionId = null;
    _selectedTraceId = null;
    _selectedErrorFingerprint = null;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_t('تم حذف السجل.', 'Diagnostics were cleared.', isArabic))),
    );
  }

  void _showDetails(NoteLogEntry entry, bool isArabic) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${entry.scope} · ${entry.event}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                SelectableText(_formatTime(entry.timestamp)),
                const SizedBox(height: 6),
                SelectableText(
                  'seq ${entry.sequence}'
                  ' · session ${entry.sessionId ?? '—'}'
                  ' · trace ${entry.traceId ?? '—'}'
                  ' · parent ${entry.parentTraceId ?? '—'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (entry.parentTraceId != null || entry.durationMs != null ||
                    entry.monotonicMicros != null) ...[
                  const SizedBox(height: 4),
                  SelectableText(
                    [
                      if (entry.parentTraceId != null)
                        'parent trace ${entry.parentTraceId}',
                      if (entry.durationMs != null)
                        '${entry.durationMs} ms',
                      if (entry.monotonicMicros != null)
                        't+${entry.monotonicMicros} µs',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                Text(entry.message.isEmpty ? '—' : entry.message),
                if (entry.errorFingerprint != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    'Fingerprint: ${entry.errorFingerprint}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (entry.errorType != null || entry.errorMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(_t('تفاصيل الخطأ', 'Error details', isArabic), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  SelectableText('${entry.errorType ?? ''}${entry.errorMessage == null ? '' : ': ${entry.errorMessage}'}'),
                ],
                if (entry.metadata.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(_t('بيانات تقنية', 'Technical metadata', isArabic), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  SelectableText(entry.metadata.entries.map((item) => '${item.key}: ${item.value}').join('\n')),
                ],
                if (entry.stackTrace != null && entry.stackTrace!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(_t('Stack trace', 'Stack trace', isArabic), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  SelectableText(entry.stackTrace!, style: const TextStyle(fontSize: 11, height: 1.35)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatTime(String timestamp) {
    final date = DateTime.tryParse(timestamp)?.toLocal();
    if (date == null) return timestamp;
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(date);
  }

  Color _levelColor(BuildContext context, String level) {
    return switch (level) {
      'error' => Theme.of(context).colorScheme.error,
      'warning' => Colors.deepOrange,
      'debug' => Theme.of(context).colorScheme.outline,
      _ => Theme.of(context).colorScheme.primary,
    };
  }

  IconData _levelIcon(String level) => switch (level) {
        'error' => Icons.error_outline_rounded,
        'warning' => Icons.warning_amber_rounded,
        'debug' => Icons.bug_report_outlined,
        _ => Icons.info_outline_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(_t('سجل تشخيص الملاحظات', 'Notes diagnostics', isArabic)),
        actions: [
          IconButton(
            tooltip: _t('حذف السجل', 'Clear logs', isArabic),
            onPressed: () => _clearLogs(isArabic),
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
          IconButton(
            tooltip: _t('تصدير السجل', 'Export logs', isArabic),
            onPressed: _isExporting ? null : () => _exportLogs(isArabic),
            icon: _isExporting
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.file_download_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: AnimatedBuilder(
        animation: _logs,
        builder: (context, _) {
          final allEntries = _logs.entries.toList(growable: false);
          final recentEntries = allEntries.reversed.toList(growable: false);
          final sessionCounts = <String, int>{};
          final traceCounts = <int, int>{};
          for (final entry in allEntries) {
            final traceId = entry.traceId;
            if (traceId != null) traceCounts[traceId] = (traceCounts[traceId] ?? 0) + 1;
          }
          for (final entry in allEntries) {
            final sessionId = entry.sessionId;
            if (sessionId != null) {
              sessionCounts[sessionId] = (sessionCounts[sessionId] ?? 0) + 1;
            }
          }
          final sessionIds = recentEntries
              .map((entry) => entry.sessionId)
              .whereType<String>()
              .toSet()
              .toList(growable: false);
          final visibleSessionIds = sessionIds.take(8).toList(growable: false);
          final traceIds = recentEntries
              .map((entry) => entry.traceId)
              .whereType<int>()
              .toSet()
              .toList(growable: false);
          final visibleTraceIds = traceIds.take(8).toList(growable: false);
          final errorGroups = _logs.errorFingerprintCounts.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
          final visibleErrorGroups = errorGroups.take(6).toList(growable: false);
          final filteredEntries = allEntries.where((entry) {
            final levelMatches = switch (_filter) {
              'errors' => entry.level == 'error',
              'warnings' => entry.level == 'warning',
              'other' => entry.level == 'debug' || entry.level == 'info',
              _ => true,
            };
            final sessionMatches = _selectedSessionId == null ||
                entry.sessionId == _selectedSessionId;
            final traceMatches = _selectedTraceId == null ||
                entry.traceId == _selectedTraceId ||
                entry.parentTraceId == _selectedTraceId;
            final errorMatches = _selectedErrorFingerprint == null ||
                entry.errorFingerprint == _selectedErrorFingerprint;
            return levelMatches &&
                sessionMatches &&
                traceMatches &&
                errorMatches;
          }).toList(growable: false);
          // A selected trace is displayed in causal sequence (oldest first).
          // The unfiltered view remains newest first for quick inspection.
          final entries = _selectedTraceId == null
              ? filteredEntries.reversed.toList(growable: false)
              : filteredEntries;

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.health_and_safety_outlined, color: Theme.of(context).colorScheme.primary, size: 28),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _t('التسجيل المحلي نشط', 'Local diagnostics active', isArabic),
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _t(
                                    '${_logs.count} سجل · ${_logs.errorCount} أخطاء · ${_logs.uniqueErrorCount} أنماط أخطاء · ${_logs.sessionCount} جلسة · ${_logs.unclosedSessionCount} غير مكتملة',
                                    '${_logs.count} entries · ${_logs.errorCount} errors · ${_logs.uniqueErrorCount} unique error signatures · ${_logs.sessionCount} sessions · ${_logs.unclosedSessionCount} unclosed',
                                    isArabic,
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Icon(_logs.isStorageReady ? Icons.check_circle_outline_rounded : Icons.sd_storage_outlined,
                              color: _logs.isStorageReady ? Colors.green : Theme.of(context).colorScheme.error),
                        ],
                      ),
                    ),
                    if (_logs.storageError != null) ...[
                      const SizedBox(height: 8),
                      Text(_logs.storageError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 11)),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(_t('معلّق: ${_logs.pendingEntryCount}', 'Pending: ${_logs.pendingEntryCount}', isArabic),
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(_t('مفقود: ${_logs.droppedEntryCount}', 'Dropped: ${_logs.droppedEntryCount}', isArabic),
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(_t('سجلات تالفة: ${_logs.corruptRecordCount}', 'Corrupt: ${_logs.corruptRecordCount}', isArabic),
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(_t('محفوظ: ${_logs.persistedEntryCount}', 'Persisted: ${_logs.persistedEntryCount}', isArabic),
                            style: Theme.of(context).textTheme.bodySmall),
                        Text(_t('إخفاقات التخزين: ${_logs.persistenceFailureCount}', 'Storage failures: ${_logs.persistenceFailureCount}', isArabic),
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: () => _runHealthCheck(isArabic),
                        icon: const Icon(Icons.health_and_safety_outlined),
                        label: Text(_t('فحص التشخيص الآن', 'Run diagnostics self-check', isArabic)),
                      ),
                    ),
                    if (visibleErrorGroups.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _t('المشكلات المتكررة', 'Recurring error signatures', isArabic),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          ChoiceChip(
                            label: Text(_t('كل الأخطاء', 'All errors', isArabic)),
                            selected: _selectedErrorFingerprint == null,
                            onSelected: (_) => setState(
                              () => _selectedErrorFingerprint = null,
                            ),
                          ),
                          for (final group in visibleErrorGroups)
                            ChoiceChip(
                              label: Text('${group.key} · ${group.value}'),
                              selected: _selectedErrorFingerprint == group.key,
                              onSelected: (_) => setState(
                                () => _selectedErrorFingerprint = group.key,
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 4),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(_t(
                        'التسجيل التفصيلي للتفاعلات',
                        'Detailed interaction tracing',
                        isArabic,
                      )),
                      subtitle: Text(_t(
                        'يسجل حركات المؤشر وتغييرات المؤشر النصي وتفاصيل العمليات دون محتوى الملاحظة.',
                        'Records pointer and caret interactions and operation timings, never note content.',
                        isArabic,
                      )),
                      value: _logs.detailedTracingEnabled,
                      onChanged: _logs.setDetailedTracingEnabled,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        _filterChip('all', _t('الكل', 'All', isArabic)),
                        _filterChip('errors', _t('الأخطاء', 'Errors', isArabic)),
                        _filterChip('warnings', _t('التحذيرات', 'Warnings', isArabic)),
                        _filterChip('other', _t('أخرى', 'Other', isArabic)),
                      ],
                    ),
                    if (sessionIds.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _t('جلسة الملاحظة', 'Editor session', isArabic),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          ChoiceChip(
                            label: Text(_t('كل الجلسات', 'All sessions', isArabic)),
                            selected: _selectedSessionId == null,
                            onSelected: (_) => setState(() => _selectedSessionId = null),
                          ),
                          for (final sessionId in visibleSessionIds)
                            ChoiceChip(
                              label: Text(
                                '${sessionId.length > 12 ? sessionId.substring(0, 12) : sessionId}'
                                ' · ${sessionCounts[sessionId] ?? 0}',
                              ),
                              selected: _selectedSessionId == sessionId,
                              onSelected: (_) => setState(
                                () => _selectedSessionId = sessionId,
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (traceIds.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _t('تسلسل العملية', 'Operation trace', isArabic),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          ChoiceChip(
                            label: Text(_t('كل العمليات', 'All traces', isArabic)),
                            selected: _selectedTraceId == null,
                            onSelected: (_) => setState(() => _selectedTraceId = null),
                          ),
                          for (final traceId in visibleTraceIds)
                            ChoiceChip(
                              label: Text('Trace #$traceId · ${traceCounts[traceId] ?? 0}'),
                              selected: _selectedTraceId == traceId,
                              onSelected: (_) => setState(() => _selectedTraceId = traceId),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.article_outlined, size: 42, color: Theme.of(context).colorScheme.outline),
                              const SizedBox(height: 10),
                              Text(_t('لا توجد سجلات في هذا التصنيف.', 'No entries in this filter.', isArabic)),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => const Divider(height: 1, indent: 54),
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          final color = _levelColor(context, entry.level);
                          return ListTile(
                            dense: true,
                            leading: Icon(_levelIcon(entry.level), color: color),
                            title: Text(
                              '${entry.scope} · ${entry.event}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_formatTime(entry.timestamp)}'
                                  ' · #${entry.sequence}'
                                  '${entry.traceId == null ? '' : ' · trace ${entry.traceId}'}'
                                  '${entry.durationMs == null ? '' : ' · ${entry.durationMs} ms'}',
                                  style: const TextStyle(fontSize: 10),
                                ),
                                if (entry.sessionId != null)
                                  Text(
                                    entry.sessionId!,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                if (entry.message.isNotEmpty)
                                  Text(entry.message, maxLines: 2, overflow: TextOverflow.ellipsis),
                              ],
                            ),
                            trailing: entry.errorType == null
                                ? null
                                : const Icon(Icons.chevron_left_rounded, size: 18),
                            onTap: () => _showDetails(entry, isArabic),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _filterChip(String value, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    );
  }
}
