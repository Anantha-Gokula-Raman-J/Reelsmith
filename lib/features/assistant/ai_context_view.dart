import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai/ai.dart';
import '../../ui/widgets.dart';

const aiPrivacyNote = 'Only text about the clip is sent; the video never leaves this device.';

/// "What the AI sees": the exact context text and the last request sent to
/// an online model. A dialog on desktop, a full-screen page on phones.
Future<void> showAiContext(BuildContext context, AssistantService service) {
  final compact = isCompact(context);
  return showDialog<void>(
    context: context,
    builder: (context) => compact
        ? Dialog.fullscreen(child: AiContextView(service: service, fullscreen: true))
        : Dialog(
            shape: const RoundedRectangleBorder(borderRadius: Radii.pageAll),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 760, maxHeight: MediaQuery.sizeOf(context).height * .85),
              child: AiContextView(service: service, fullscreen: false),
            ),
          ),
  );
}

/// Pretty-prints JSON text; returns it unchanged when it is not JSON.
String prettyJson(String text) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
  } catch (_) {
    return text;
  }
}

/// The system message with its trailing clip JSON pretty-printed.
String prettyContext(String context) {
  final at = context.indexOf(OfflinePlanner.contextMarker);
  if (at < 0) return context;
  final head = context.substring(0, at + OfflinePlanner.contextMarker.length).trimRight();
  return '$head\n${prettyJson(context.substring(at + OfflinePlanner.contextMarker.length))}';
}

class AiContextView extends StatelessWidget {
  const AiContextView({super.key, required this.service, required this.fullscreen});
  final AssistantService service;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final ctx = prettyContext(service.buildContext());
    final last = service.lastSentPayload;
    final lastPretty = last == null ? null : prettyJson(last);
    final mono = t.textTheme.bodySmall?.copyWith(
      fontFamily: 'Consolas',
      fontFamilyFallback: const ['Roboto Mono', 'monospace'],
      color: k.textPrimary,
      height: 1.45,
    );

    Widget block(String label, String? text, {String? empty, Key? key}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(label),
        const SizedBox(height: Space.s2),
        Container(
          key: key,
          padding: const EdgeInsets.all(Space.s3),
          decoration: BoxDecoration(
            color: k.muted,
            borderRadius: Radii.elementAll,
            border: Border.all(color: k.border),
          ),
          child: text == null ? Text(empty ?? '', style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary)) : SelectableText(text, style: mono),
        ),
      ],
    );

    final copy = TextButton.icon(
      key: const ValueKey('aiCopyContext'),
      onPressed: () async {
        final all = StringBuffer('Context\n$ctx\n');
        if (lastPretty != null) all.write('\nLast request\n$lastPretty\n');
        await Clipboard.setData(ClipboardData(text: all.toString()));
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(persist: false, content: Text('Copied to the clipboard')));
        }
      },
      icon: const Icon(Icons.copy_rounded, size: 18),
      label: const Text('Copy'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(fullscreen ? Space.s1 : Space.s6, fullscreen ? Space.s2 : Space.s5, Space.s3, Space.s2),
          child: Row(
            children: [
              if (fullscreen) IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
              Expanded(
                child: Text('What the AI sees', style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              ),
              copy,
              if (!fullscreen) IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(fullscreen ? Space.s4 : Space.s6, 0, fullscreen ? Space.s4 : Space.s6, Space.s6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 18, color: k.textSuccess),
                    const SizedBox(width: Space.s2),
                    Expanded(
                      child: Text(
                        aiPrivacyNote,
                        key: const ValueKey('aiPrivacyNote'),
                        style: t.textTheme.bodyMedium?.copyWith(color: k.textPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s2),
                Text(
                  'No file names or paths are included; the clip is called "the current clip". A privacy guard checks every request before it is sent.',
                  style: t.textTheme.bodySmall?.copyWith(color: k.textSecondary),
                ),
                const SizedBox(height: Space.s5),
                block('Context sent with every request', ctx, key: const ValueKey('aiContextText')),
                const SizedBox(height: Space.s5),
                block(
                  'Last request',
                  lastPretty,
                  key: const ValueKey('aiLastRequest'),
                  empty: 'Nothing has been sent to an online model yet. The on-device assistant sends nothing.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
