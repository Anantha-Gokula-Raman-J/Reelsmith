import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../core/models/media_info.dart';
import '../../core/models/options.dart';
import '../../core/util/time_format.dart';
import '../../ui/widgets.dart';
import '../convert/convert_options_panel.dart';

/// Media list + batch convert panel. Supports converting one file or any
/// selection (batch), plus merge and audio extraction of the selection.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    if (isCompact(context)) return _CompactLibrary(onAddFiles: onAddFiles, onAddFolder: onAddFolder);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 980;
        final list = _MediaList(onAddFiles: onAddFiles, onAddFolder: onAddFolder);
        final panel = const _ConvertPanel();
        if (c.items.isEmpty) return list;
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: list),
              VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
              SizedBox(width: 380, child: panel),
            ],
          );
        }
        return Column(
          children: [
            Expanded(flex: 5, child: list),
            const Divider(),
            Expanded(flex: 6, child: panel),
          ],
        );
      },
    );
  }
}

class _MediaList extends StatelessWidget {
  const _MediaList({required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final ready = c.toolStatus == ToolStatus.ready;
    if (c.items.isEmpty) {
      return EmptyState(
        icon: Icons.video_library_rounded,
        title: c.toolStatus == ToolStatus.error ? 'FFmpeg unavailable' : 'Drop videos here',
        message: c.toolStatus == ToolStatus.error
            ? c.toolMessage
            : 'Add a single video or a whole folder to compress, convert, trim, make GIFs or capture snapshots. Drag & drop works anywhere in the window.',
        action: Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(onPressed: ready ? onAddFiles : null, icon: const Icon(Icons.video_file_outlined), label: const Text('Add files')),
            OutlinedButton.icon(onPressed: ready ? onAddFolder : null, icon: const Icon(Icons.folder_open_outlined), label: const Text('Add folder')),
          ],
        ),
      );
    }
    final usable = c.items.where((i) => i.usable).toList();
    final selected = c.selectedItems;
    final allSelected = usable.isNotEmpty && selected.length == usable.length;
    final totalBytes = selected.fold<int>(0, (s, i) => s + (i.info?.sizeBytes ?? 0));
    final totalDur = selected.fold<Duration>(Duration.zero, (s, i) => s + (i.info?.duration ?? Duration.zero));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
          child: Row(
            children: [
              Text('Media', style: t.textTheme.headlineSmall),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  selected.isEmpty
                      ? '${c.items.length} files'
                      : '${selected.length} of ${c.items.length} selected · ${formatBytes(totalBytes)} · ${formatClock(totalDur)}',
                  style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OutlinedButton.icon(onPressed: onAddFiles, icon: const Icon(Icons.video_file_outlined, size: 18), label: const Text('Files')),
              const SizedBox(width: 8),
              OutlinedButton.icon(onPressed: onAddFolder, icon: const Icon(Icons.folder_open_outlined, size: 18), label: const Text('Folder')),
              const SizedBox(width: 4),
              _SelectionMenu(selected: selected),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Checkbox(
                tristate: true,
                value: allSelected ? true : (selected.isEmpty ? false : null),
                onChanged: usable.isEmpty ? null : (_) => c.selectAll(!allSelected),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: usable.isEmpty ? null : () => c.selectAll(!allSelected),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(allSelected ? 'Deselect all' : 'Select all', style: t.textTheme.bodySmall),
                ),
              ),
              const Spacer(),
              if (c.items.any((i) => i.error != null))
                TextButton.icon(
                  onPressed: () => c.removeItems(c.items.where((i) => i.error != null)),
                  icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                  label: const Text('Remove unreadable'),
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
            itemCount: c.items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (context, i) => _MediaTile(item: c.items[i]),
          ),
        ),
      ],
    );
  }
}

class _SelectionMenu extends StatelessWidget {
  const _SelectionMenu({required this.selected});
  final List<LibraryItem> selected;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    void queued(int n, String what) {
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          content: Text('$n $what job${n == 1 ? '' : 's'} added to the queue'),
          action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
        ),
      );
    }

    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.library_music_outlined, size: 18),
          onPressed: selected.isEmpty ? null : () => queued(c.extractAudio(selected).length, 'audio'),
          child: Text('Extract audio (${c.settings.audioFormat.label})'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.merge_type_rounded, size: 18),
          onPressed: selected.length < 2 ? null : () => queued([c.merge(selected, reencode: false)].length, 'fast merge'),
          child: const Text('Merge selected — fast (no re-encode)'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.auto_fix_high_outlined, size: 18),
          onPressed: selected.length < 2 ? null : () => queued([c.merge(selected, reencode: true)].length, 'merge'),
          child: const Text('Merge selected — re-encode (any sources)'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.gif_box_outlined, size: 18),
          onPressed: selected.isEmpty ? null : () => queued(selected.map((s) => c.animated(s)).length, 'GIF'),
          child: const Text('Make GIFs of whole videos'),
        ),
        const Divider(),
        MenuItemButton(
          leadingIcon: const Icon(Icons.playlist_remove_rounded, size: 18),
          onPressed: selected.isEmpty ? null : () => c.removeItems(selected),
          child: const Text('Remove selected from list'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.clear_all_rounded, size: 18),
          onPressed: () => c.removeItems(c.items.toList()),
          child: const Text('Clear list'),
        ),
      ],
      builder: (context, menu, _) =>
          IconButton(tooltip: 'More actions', onPressed: () => menu.isOpen ? menu.close() : menu.open(), icon: const Icon(Icons.more_vert_rounded)),
    );
  }
}

String mediaSummary(MediaInfo info) {
  final parts = <String>[];
  final v = info.video;
  final size = info.displaySize;
  if (v != null && size != null) {
    parts.add('${size.$1}×${size.$2}');
    parts.add(v.codec.toUpperCase());
    if (v.fps > 0) parts.add('${v.fps.toStringAsFixed(v.fps == v.fps.roundToDouble() ? 0 : 2)} fps');
    if (v.bitDepth > 8) parts.add('${v.bitDepth}-bit');
  } else {
    parts.add('Audio only');
  }
  if (info.hasAudio) parts.add('${info.audioStreams.first.codec.toUpperCase()}${info.audioStreams.length > 1 ? ' ×${info.audioStreams.length}' : ''}');
  parts.add(formatClock(info.duration));
  parts.add(formatBytes(info.sizeBytes));
  return parts.join('  ·  ');
}

class _MediaTile extends StatelessWidget {
  const _MediaTile({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final t = Theme.of(context);
    final info = item.info;
    return Material(
      color: item.selected ? AppTokens.of(context).overlayHover : Colors.transparent,
      borderRadius: Radii.elementAll,
      child: InkWell(
        borderRadius: Radii.elementAll,
        onTap: () => c.toggleSelected(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              Checkbox(value: item.selected, onChanged: item.usable ? (v) => c.toggleSelected(item, v) : null),
              const SizedBox(width: 4),
              MediaPoster(item: item),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    if (item.probing)
                      Text('Reading media info…', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant))
                    else if (item.error != null)
                      Text(
                        item.error!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error),
                      )
                    else if (info != null)
                      Text(
                        mediaSummary(info),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      item.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant.withValues(alpha: 0.7)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(tooltip: 'Play', onPressed: item.usable ? () => c.openInPlayer(item) : null, icon: const Icon(Icons.play_arrow_rounded, size: 22)),
              IconButton(
                tooltip: 'Open in editor (trim, GIF, snapshot)',
                onPressed: item.usable && (info?.hasVideo ?? false) ? () => c.openInEditor(item) : null,
                icon: const Icon(Icons.content_cut_rounded, size: 20),
              ),
              IconButton(
                tooltip: 'Convert only this file',
                onPressed: item.usable
                    ? () {
                        final jobs = c.convert([item]);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            persist: false,
                            content: Text(jobs.first.status.isFinished ? jobs.first.message : 'Converting ${item.name}'),
                            action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
                          ),
                        );
                      }
                    : null,
                icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
              ),
              IconButton(tooltip: 'Remove from list', onPressed: () => c.removeItems([item]), icon: const Icon(Icons.close_rounded, size: 18)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Poster thumbnail with a duration badge (library, player playlist).
class MediaPoster extends StatelessWidget {
  const MediaPoster({super.key, required this.item, this.width = 112, this.height = 63});
  final LibraryItem item;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final poster = item.poster;
    return ClipRRect(
      borderRadius: Radii.innerAll,
      child: Container(
        width: width,
        height: height,
        color: t.colorScheme.surfaceContainerHighest,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (poster != null)
              Image.file(File(poster), fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox())
            else
              Icon(
                item.error != null ? Icons.broken_image_outlined : (item.info?.hasVideo == false ? Icons.audiotrack_rounded : Icons.movie_outlined),
                color: t.colorScheme.onSurfaceVariant,
              ),
            if (item.info != null)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(4)),
                  child: Text(
                    formatClock(item.info!.duration),
                    style: const TextStyle(color: Colors.white, fontSize: 10.5, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ConvertPanel extends StatelessWidget {
  const _ConvertPanel();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final selected = c.selectedItems;
    final out = c.settings.output;
    final where = switch (out.location) {
      OutputLocation.subfolder => '“${out.subfolderName}” folder next to each video',
      OutputLocation.sameFolder => 'Same folder as each video',
      OutputLocation.custom => out.customFolder ?? 'Custom folder (not set)',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Row(
            children: [
              Icon(Icons.compress_rounded, color: t.colorScheme.primary),
              const SizedBox(width: 8),
              Text('Compress & convert', style: t.textTheme.titleMedium),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: ConvertOptionsPanel(
              options: c.settings.convert,
              onChanged: (o) => c.updateSettings(c.settings.copyWith(convert: o)),
            ),
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: () => c.go(AppPage.settings),
                borderRadius: BorderRadius.circular(6),
                child: Row(
                  children: [
                    Icon(Icons.folder_outlined, size: 16, color: t.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Saves to: $where',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                      ),
                    ),
                    Text('Change', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('convertSelected'),
                onPressed: selected.isEmpty || c.toolStatus != ToolStatus.ready
                    ? null
                    : () {
                        final jobs = c.convert(selected);
                        final failed = jobs.where((j) => j.status.isFinished).length;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            persist: false,
                            content: Text('${jobs.length - failed} queued${failed > 0 ? ', $failed could not start (see Queue)' : ''}'),
                            action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
                          ),
                        );
                      },
                icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                label: Text(selected.length <= 1 ? 'Convert${selected.isEmpty ? '' : ' 1 video'}' : 'Convert ${selected.length} videos'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Where outputs go, in words (fixed public folders on Android).
String outputLocationText(AppController c) {
  final roots = c.engine?.outputRoots;
  if (roots != null) return 'Movies/Reelsmith (videos) · Pictures/Reelsmith (GIFs & images) · Music/Reelsmith (audio)';
  final out = c.settings.output;
  return switch (out.location) {
    OutputLocation.subfolder => '“${out.subfolderName}” folder next to each video',
    OutputLocation.sameFolder => 'Same folder as each video',
    OutputLocation.custom => out.customFolder ?? 'Custom folder (not set)',
  };
}

/// One-line summary of the current convert options, e.g. `Visually lossless · H.265 · MP4`.
String convertSummary(ConvertOptions o) => [
  o.quality == QualityMode.targetSize ? 'Target ${o.targetSizeMb.toStringAsFixed(o.targetSizeMb % 1 == 0 ? 0 : 1)} MB' : o.quality.label,
  if (o.quality != QualityMode.lossless) o.codec.label.split(' /').first,
  o.container.label,
].join(' · ');

void startConvert(BuildContext context, List<LibraryItem> selected) {
  final c = AppScope.read(context);
  final jobs = c.convert(selected);
  final failed = jobs.where((j) => j.status.isFinished).length;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      persist: false,
      content: Text('${jobs.length - failed} queued${failed > 0 ? ', $failed could not start (see Queue)' : ''}'),
      action: SnackBarAction(label: 'View', onPressed: () => c.go(AppPage.queue)),
    ),
  );
}

Future<void> showAddSheet(BuildContext context, {required VoidCallback onAddFiles, required VoidCallback onAddFolder}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (ctx) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.video_file_outlined),
            title: const Text('Videos'),
            subtitle: const Text('Pick one or more videos'),
            onTap: () {
              Navigator.pop(ctx);
              onAddFiles();
            },
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: const Text('Folder'),
            subtitle: const Text('Every video in a folder (batch)'),
            onTap: () {
              Navigator.pop(ctx);
              onAddFolder();
            },
          ),
        ],
      ),
    ),
  ),
);

/// Convert options in a draggable bottom sheet (phone layout).
Future<void> showConvertOptionsSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (ctx) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.85,
    minChildSize: 0.4,
    maxChildSize: 0.95,
    builder: (ctx, scroll) {
      final c = AppScope.of(ctx);
      final t = Theme.of(ctx);
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(
            children: [
              Expanded(child: Text('Compress & convert', style: t.textTheme.titleLarge)),
              // Always reachable, unlike a button at the end of a long list.
              FilledButton.tonal(key: const ValueKey('optionsDone'), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
            ],
          ),
          const SizedBox(height: 4),
          Text('Saved to ${outputLocationText(c)}', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          ConvertOptionsPanel(
            options: c.settings.convert,
            onChanged: (o) => c.updateSettings(c.settings.copyWith(convert: o)),
          ),
        ],
      );
    },
  ),
);

class _CompactLibrary extends StatelessWidget {
  const _CompactLibrary({required this.onAddFiles, required this.onAddFolder});
  final VoidCallback onAddFiles;
  final VoidCallback onAddFolder;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final t = Theme.of(context);
    final ready = c.toolStatus == ToolStatus.ready;
    if (c.items.isEmpty) {
      return EmptyState(
        icon: Icons.video_library_rounded,
        title: c.toolStatus == ToolStatus.error ? 'Media engine unavailable' : 'Add videos to start',
        message: c.toolStatus == ToolStatus.error
            ? c.toolMessage
            : 'Compress without visible quality loss, convert, trim, make GIFs and capture snapshots — one video or a whole folder at a time.',
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              key: const ValueKey('addVideos'),
              onPressed: ready ? onAddFiles : null,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add videos'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: ready ? onAddFolder : null, icon: const Icon(Icons.folder_open_outlined), label: const Text('Add a folder')),
          ],
        ),
      );
    }
    final usable = c.items.where((i) => i.usable).toList();
    final selected = c.selectedItems;
    final allSelected = usable.isNotEmpty && selected.length == usable.length;
    final bytes = selected.fold<int>(0, (s, i) => s + (i.info?.sizeBytes ?? 0));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Media', style: t.textTheme.headlineSmall),
                    Text(
                      selected.isEmpty
                          ? '${c.items.length} videos · tap to select'
                          : '${selected.length} of ${c.items.length} selected · ${formatBytes(bytes)}',
                      style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Add videos',
                onPressed: () => showAddSheet(context, onAddFiles: onAddFiles, onAddFolder: onAddFolder),
                icon: const Icon(Icons.add_rounded),
              ),
              IconButton(
                tooltip: allSelected ? 'Deselect all' : 'Select all',
                onPressed: usable.isEmpty ? null : () => c.selectAll(!allSelected),
                icon: Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded),
              ),
              _SelectionMenu(selected: selected),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            itemCount: c.items.length,
            itemBuilder: (context, i) => _CompactTile(item: c.items[i]),
          ),
        ),
        Material(
          color: t.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('convertOptions'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showConvertOptionsSheet(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                      child: Row(
                        children: [
                          Icon(Icons.tune_rounded, size: 20, color: t.colorScheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(convertSummary(c.settings.convert), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const ValueKey('convertSelected'),
                  onPressed: selected.isEmpty || !ready ? null : () => startConvert(context, selected),
                  icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text(selected.length <= 1 ? 'Convert' : 'Convert ${selected.length}'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactTile extends StatelessWidget {
  const _CompactTile({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final t = Theme.of(context);
    final info = item.info;
    final canEdit = item.usable && (info?.hasVideo ?? false);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppTokens.of(context).card,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.containerAll,
          side: item.selected
              ? BorderSide(color: AppTokens.of(context).focusRing.withValues(alpha: .7), width: 1.5)
              : BorderSide(color: AppTokens.of(context).border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => c.toggleSelected(item),
          onLongPress: canEdit ? () => c.openInEditor(item) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
            child: Row(
              children: [
                Stack(
                  children: [
                    MediaPoster(item: item),
                    if (item.usable)
                      Positioned(
                        left: 4,
                        top: 4,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.selected ? t.colorScheme.primary : Colors.black45,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: item.selected ? const Icon(Icons.check_rounded, size: 15, color: Colors.white) : null,
                        ),
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      if (item.probing)
                        Text('Reading media info…', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant))
                      else if (item.error != null)
                        Text(
                          item.error!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error),
                        )
                      else if (info != null)
                        Text(
                          mediaSummary(info),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Actions',
                  onSelected: (v) {
                    switch (v) {
                      case 'play':
                        c.openInPlayer(item);
                      case 'edit':
                        c.openInEditor(item);
                      case 'convert':
                        startConvert(context, [item]);
                      case 'remove':
                        c.removeItems([item]);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'play',
                      enabled: item.usable,
                      child: const ListTile(leading: Icon(Icons.play_arrow_rounded), title: Text('Play')),
                    ),
                    PopupMenuItem(
                      value: 'edit',
                      enabled: canEdit,
                      child: const ListTile(leading: Icon(Icons.content_cut_rounded), title: Text('Edit · trim · GIF')),
                    ),
                    PopupMenuItem(
                      value: 'convert',
                      enabled: item.usable,
                      child: const ListTile(leading: Icon(Icons.compress_rounded), title: Text('Convert only this')),
                    ),
                    const PopupMenuItem(
                      value: 'remove',
                      child: ListTile(leading: Icon(Icons.close_rounded), title: Text('Remove from list')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
