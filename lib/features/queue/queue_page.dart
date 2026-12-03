import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/theme.dart' show monoFont;
import '../../core/jobs/job.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';

/// Shows every job with its own % and the duration-weighted overall %.
class QueuePage extends StatelessWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    return ListenableBuilder(
      listenable: c.queue,
      builder: (context, _) {
        final q = c.queue;
        final jobs = q.jobs;
        final t = Theme.of(context);
        if (jobs.isEmpty) {
          return EmptyState(
            icon: Icons.motion_photos_on_outlined,
            title: 'Queue is empty',
            message: 'Conversions, GIFs, snapshots and exports appear here with live progress.',
            action: FilledButton.icon(onPressed: () => c.go(AppPage.library), icon: const Icon(Icons.video_library_outlined), label: const Text('Go to Media')),
          );
        }
        final s = q.stats;
        final running = jobs.where((j) => j.status == JobStatus.running).toList();
        final eta = running.map((j) => j.eta).whereType<Duration>().fold<Duration?>(null, (a, b) => a == null || b > a ? b : a);
        final done = jobs.where((j) => j.status == JobStatus.done).toList();
        final saved = done.fold<int>(0, (sum, j) => sum + ((j.sourceSize ?? 0) - (j.outputSize ?? j.sourceSize ?? 0)));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: isCompact(context)
                  ? const EdgeInsets.fromLTRB(Space.s5, Space.s4, Space.s2, Space.s3)
                  : const EdgeInsets.fromLTRB(Space.s8, Space.s6, Space.s6, Space.s4),
              child: isCompact(context)
                  ? PageHeader(
                      title: 'Queue',
                      subtitle: '${s.finished} of ${s.total} finished',
                      actions: [
                        IconButton(
                          tooltip: q.paused ? 'Resume' : 'Pause',
                          onPressed: s.isBusy ? () => q.setPaused(!q.paused) : null,
                          icon: Icon(q.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                        ),
                        IconButton(tooltip: 'Cancel all', onPressed: s.isBusy ? q.cancelAll : null, icon: const Icon(Icons.stop_rounded)),
                        IconButton(tooltip: 'Clear finished', onPressed: s.finished > 0 ? q.clearFinished : null, icon: const Icon(Icons.clear_all_rounded)),
                        PopupMenuButton<int>(
                          tooltip: 'Parallel jobs',
                          icon: const Icon(Icons.layers_outlined),
                          initialValue: c.settings.concurrency,
                          onSelected: (v) => c.updateSettings(c.settings.copyWith(concurrency: v)),
                          itemBuilder: (_) => [
                            for (final n in const [1, 2, 3]) PopupMenuItem(value: n, child: Text('$n job${n == 1 ? '' : 's'} at a time')),
                          ],
                        ),
                      ],
                    )
                  : PageHeader(
                      title: 'Queue',
                      subtitle: s.isBusy ? '${s.running} running · ${s.total - s.finished} left' : 'All jobs finished',
                      actions: [
                        _ConcurrencyPicker(controller: c),
                        const SizedBox(width: Space.s2),
                        OutlinedButton.icon(
                          onPressed: s.isBusy ? () => q.setPaused(!q.paused) : null,
                          icon: Icon(q.paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 18),
                          label: Text(q.paused ? 'Resume' : 'Pause'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: s.isBusy ? q.cancelAll : null,
                          icon: const Icon(Icons.stop_rounded, size: 18),
                          label: const Text('Cancel all'),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: s.finished > 0 ? q.clearFinished : null,
                          icon: const Icon(Icons.clear_all_rounded, size: 18),
                          label: const Text('Clear finished'),
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: isCompact(context) ? Space.s4 : Space.s8),
              child: SectionCard(
                padding: const EdgeInsets.all(Space.s5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(pct(s.overall), key: const ValueKey('overallPercent'), style: t.textTheme.displaySmall),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              [
                                '${s.finished} of ${s.total} finished',
                                if (s.failed > 0) '${s.failed} failed',
                                if (q.paused) 'paused',
                                if (eta != null && s.isBusy) 'about ${formatEta(eta)} left for current',
                                if (saved > 0) '${formatBytes(saved)} saved',
                              ].join('  ·  '),
                              style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Space.s3),
                    PercentBar(value: s.overall, height: 8),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(isCompact(context) ? Space.s4 : Space.s8, Space.s3, isCompact(context) ? Space.s4 : Space.s8, Space.s6),
                itemCount: jobs.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) => JobTile(job: jobs[i]),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ConcurrencyPicker extends StatelessWidget {
  const _ConcurrencyPicker({required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'How many jobs run at the same time',
      child: SegmentedButton<int>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: 1, label: Text('1×')),
          ButtonSegment(value: 2, label: Text('2×')),
          ButtonSegment(value: 3, label: Text('3×')),
        ],
        selected: {controller.settings.concurrency.clamp(1, 3)},
        onSelectionChanged: (v) => controller.updateSettings(controller.settings.copyWith(concurrency: v.first)),
      ),
    );
  }
}

class JobTile extends StatelessWidget {
  const JobTile({super.key, required this.job});
  final Job job;

  IconData get _icon => switch (job.kind) {
    JobKind.convert => Icons.movie_outlined,
    JobKind.gif => Icons.gif_box_outlined,
    JobKind.snapshot => Icons.photo_camera_outlined,
    JobKind.frames => Icons.burst_mode_outlined,
    JobKind.audio => Icons.music_note_outlined,
    JobKind.merge => Icons.merge_type_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final q = c.queue;
    final t = Theme.of(context);
    final details = <String>[
      if (job.subtitle.isNotEmpty) job.subtitle,
      if (job.status == JobStatus.running && job.speed != null) '${job.speed!.toStringAsFixed(2)}× speed',
      if (job.status == JobStatus.running && job.eta != null) '${formatEta(job.eta!)} left',
      if (job.status == JobStatus.done && job.outputSize != null) formatBytes(job.outputSize!),
      if (job.status == JobStatus.done && job.savings != null)
        job.savings! >= 0 ? '${(job.savings! * 100).toStringAsFixed(0)}% smaller' : '${(-job.savings! * 100).toStringAsFixed(0)}% larger',
      if (job.status.isFinished && job.elapsed != null) 'took ${formatEta(job.elapsed!)}',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconDisc(
                  icon: _icon,
                  size: 40,
                  tone: switch (job.status) {
                    JobStatus.done => Tone.success,
                    JobStatus.failed => Tone.error,
                    JobStatus.running => Tone.accent,
                    _ => Tone.neutral,
                  },
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(job.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        details.join('  ·  '),
                        maxLines: isCompact(context) ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                jobStatusChip(job),
                const SizedBox(width: 4),
                if (job.status.isActive) IconButton(tooltip: 'Cancel', onPressed: () => q.cancel(job), icon: const Icon(Icons.close_rounded, size: 18)),
                if (isCompact(context))
                  _JobMenu(job: job, onLog: () => _showLog(context))
                else ...[
                  if (job.status == JobStatus.done) ...[
                    IconButton(tooltip: 'Open', onPressed: () => c.openOutput(job.outputPath), icon: const Icon(Icons.open_in_new_rounded, size: 18)),
                    IconButton(
                      tooltip: 'Show in folder',
                      onPressed: () => c.revealOutput(job.outputPath),
                      icon: const Icon(Icons.folder_open_outlined, size: 18),
                    ),
                  ],
                  if ((job.status == JobStatus.failed || job.status == JobStatus.cancelled) && job.command.isRunnable)
                    IconButton(tooltip: 'Retry', onPressed: () => q.retry(job), icon: const Icon(Icons.refresh_rounded, size: 18)),
                  IconButton(tooltip: 'Details & log', onPressed: () => _showLog(context), icon: const Icon(Icons.article_outlined, size: 18)),
                  if (job.status.isFinished)
                    IconButton(tooltip: 'Remove', onPressed: () => q.remove(job), icon: const Icon(Icons.delete_outline_rounded, size: 18)),
                ],
              ],
            ),
            if (job.status == JobStatus.running || job.status == JobStatus.queued) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: PercentBar(value: job.progress, label: job.status == JobStatus.queued ? 'Waiting…' : job.message, height: 5),
              ),
            ],
            if (job.status == JobStatus.failed || job.status == JobStatus.skipped)
              Padding(
                padding: const EdgeInsets.only(top: Space.s2, left: 52),

                child: Text(
                  job.message,
                  style: t.textTheme.bodySmall?.copyWith(color: job.status == JobStatus.failed ? t.colorScheme.error : t.colorScheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showLog(BuildContext context) {
    final text = ['Output: ${job.outputPath}', 'Inputs:\n  ${job.inputPaths.join('\n  ')}', '', ...job.log].join('\n');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(job.title, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 720,
          height: 420,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Theme.of(ctx).colorScheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(8)),
            child: SingleChildScrollView(reverse: true, child: SelectableText(text, style: monoFont)),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }
}

/// Phone: secondary job actions in one overflow menu.
class _JobMenu extends StatelessWidget {
  const _JobMenu({required this.job, required this.onLog});
  final Job job;
  final VoidCallback onLog;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final q = c.queue;
    final done = job.status == JobStatus.done;
    final canRetry = (job.status == JobStatus.failed || job.status == JobStatus.cancelled) && job.command.isRunnable;
    return PopupMenuButton<String>(
      tooltip: 'More',
      onSelected: (v) {
        switch (v) {
          case 'open':
            c.openOutput(job.outputPath);
          case 'share':
            c.caps.share ? c.shareOutput(job.outputPath) : c.revealOutput(job.outputPath);
          case 'retry':
            q.retry(job);
          case 'log':
            onLog();
          case 'remove':
            q.remove(job);
        }
      },
      itemBuilder: (_) => [
        if (done)
          const PopupMenuItem(
            value: 'open',
            child: ListTile(leading: Icon(Icons.open_in_new_rounded), title: Text('Open')),
          ),
        if (done)
          PopupMenuItem(
            value: 'share',
            child: ListTile(
              leading: Icon(c.caps.share ? Icons.share_rounded : Icons.folder_open_outlined),
              title: Text(c.caps.share ? 'Share' : 'Show in folder'),
            ),
          ),
        if (canRetry)
          const PopupMenuItem(
            value: 'retry',
            child: ListTile(leading: Icon(Icons.refresh_rounded), title: Text('Retry')),
          ),
        const PopupMenuItem(
          value: 'log',
          child: ListTile(leading: Icon(Icons.article_outlined), title: Text('Details & log')),
        ),
        if (job.status.isFinished)
          const PopupMenuItem(
            value: 'remove',
            child: ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('Remove')),
          ),
      ],
    );
  }
}
