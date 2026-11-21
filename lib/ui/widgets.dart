import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../core/jobs/job.dart';
import 'tokens.dart';

export 'tokens.dart';

/// Rounded app mark used in the sidebar header and About dialog.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.26),
      child: Image.asset(
        'assets/branding/reelsmith_icon.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(gradient: Brand.gradient),
          child: Icon(Icons.movie_creation_rounded, color: Colors.white, size: size * 0.6),
        ),
      ),
    );
  }
}

/// Astryx-style surface: card background, role radius, quiet border and an
/// optional elevation (soft drop shadow; inset ring in dark mode).
class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.elevation = Elevation.none,
    this.radius = Radii.containerAll,
    this.padding,
    this.color,
    this.border = true,
    this.clip = false,
  });
  final Widget child;
  final Elevation elevation;
  final BorderRadius radius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final bool border;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final ring = k.ring(elevation);
    return Container(
      padding: padding,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: color ?? k.card,
        borderRadius: radius,
        border: ring ?? (border ? Border.all(color: k.border) : null),
        boxShadow: k.shadow(elevation),
      ),
      child: child,
    );
  }
}

/// Titled card section (Astryx Card + Section heading).
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.title, this.icon, this.trailing, required this.child, this.padding = const EdgeInsets.all(Space.s4)});
  final String? title;
  final IconData? icon;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  if (icon != null) ...[Icon(icon, size: 18, color: k.textSecondary), const SizedBox(width: Space.s2)],
                  Expanded(child: Text(title!, style: t.textTheme.titleSmall)),
                  ?trailing,
                ],
              ),
              const SizedBox(height: Space.s3),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// Page title row: heading, optional supporting text and actions.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.leading});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: Space.s2)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: t.textTheme.headlineSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: t.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis)],
            ],
          ),
        ),
        for (final a in actions) ...[const SizedBox(width: Space.s2), a],
      ],
    );
  }
}

/// Label above a control (Astryx Field).
class Field extends StatelessWidget {
  const Field({super.key, required this.label, required this.child, this.help});
  final String label;
  final String? help;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: t.textTheme.labelMedium?.copyWith(color: k.textSecondary)),
        const SizedBox(height: 6),
        child,
        if (help != null) ...[const SizedBox(height: Space.s1), Text(help!, style: t.textTheme.bodySmall)],
      ],
    );
  }
}

/// Compact dropdown bound to an enum-like list (Astryx Selector).
class Choice<T> extends StatelessWidget {
  const Choice({super.key, required this.value, required this.items, required this.label, required this.onChanged, this.enabled});
  final T value;
  final List<T> items;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;
  final bool Function(T)? enabled;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return DropdownButtonFormField<T>(
      key: ValueKey(value),
      initialValue: items.contains(value) ? value : null,
      isExpanded: true,
      isDense: true,
      icon: Icon(Icons.unfold_more_rounded, size: 18, color: k.textSecondary),
      dropdownColor: k.surface,
      style: Theme.of(context).textTheme.bodyMedium,
      borderRadius: Radii.containerAll,
      items: [
        for (final i in items)
          DropdownMenuItem<T>(
            value: i,
            enabled: enabled?.call(i) ?? true,
            child: Text(
              label(i),
              overflow: TextOverflow.ellipsis,
              style: (enabled?.call(i) ?? true) ? null : TextStyle(color: k.textDisabled),
            ),
          ),
      ],
      onChanged: onChanged == null ? null : (v) => v == null ? null : onChanged!(v),
    );
  }
}

/// Astryx Badge: muted tone fill + tone text, pill shape.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, this.tone = Tone.neutral, this.icon, this.color});
  final String label;
  final Tone tone;
  final IconData? icon;

  /// Overrides the tone's text colour (fill derives from it).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    var (fill, fg) = k.tone(tone);
    if (color != null) {
      fg = color!;
      fill = color!.withValues(alpha: .14);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: 3),
      decoration: BoxDecoration(color: fill, borderRadius: Radii.pill),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: Space.s1)],
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg, height: 1.2),
          ),
        ],
      ),
    );
  }
}

/// Small coloured status dot (Astryx StatusDot).
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.tone, this.size = 8});
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    final c = switch (tone) {
      Tone.neutral => k.textDisabled,
      Tone.info => k.info,
      Tone.success => k.success,
      Tone.warning => k.warning,
      Tone.error => k.error,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}

/// Keyboard shortcut hint (Astryx Kbd).
class Kbd extends StatelessWidget {
  const Kbd(this.keys, {super.key});
  final String keys;

  @override
  Widget build(BuildContext context) {
    final k = AppTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: k.muted,
        borderRadius: Radii.innerAll,
        border: Border.all(color: k.borderEmphasized),
      ),
      child: Text(
        keys,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: k.textSecondary, height: 1.3),
      ),
    );
  }
}

Widget jobStatusChip(Job job) => switch (job.status) {
  JobStatus.queued => const StatusChip(label: 'Queued', icon: Icons.schedule_rounded),
  JobStatus.running => StatusChip(label: '${(job.progress * 100).toStringAsFixed(job.progress < 0.1 ? 1 : 0)}%', tone: Tone.info, icon: Icons.sync_rounded),
  JobStatus.done => const StatusChip(label: 'Done', tone: Tone.success, icon: Icons.check_circle_rounded),
  JobStatus.failed => const StatusChip(label: 'Failed', tone: Tone.error, icon: Icons.error_rounded),
  JobStatus.cancelled => const StatusChip(label: 'Cancelled', tone: Tone.warning, icon: Icons.cancel_rounded),
  JobStatus.skipped => const StatusChip(label: 'Skipped', icon: Icons.redo_rounded),
};

/// Astryx EmptyState: neutral icon tile, title, message, optional action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Surface(
                elevation: Elevation.low,
                radius: const BorderRadius.all(Radius.circular(18)),
                child: SizedBox(width: 64, height: 64, child: Icon(icon, size: 28, color: k.textPrimary)),
              ),
              const SizedBox(height: Space.s5),
              Text(title, style: t.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: Space.s2),
              Text(
                message,
                style: t.textTheme.bodyMedium?.copyWith(color: k.textSecondary),
                textAlign: TextAlign.center,
              ),
              if (action != null) ...[const SizedBox(height: Space.s5), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Labeled percentage bar (Astryx ProgressBar) for per-job and overall progress.
class PercentBar extends StatelessWidget {
  const PercentBar({super.key, required this.value, this.label, this.trailing, this.height = 6, this.color});
  final double value;
  final String? label;
  final String? trailing;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final k = AppTokens.of(context);
    final pct = (value.clamp(0, 1) * 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null || trailing != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                if (label != null)
                  Expanded(
                    child: Text(label!, style: t.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                  ),
                Text(
                  trailing ?? '${pct.toStringAsFixed(1)}%',
                  style: t.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: k.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
        ClipRRect(
          borderRadius: Radii.pill,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0, 1).toDouble()),
            duration: Motion.of(context, Motion.medium),
            curve: Motion.ease,
            builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: height, color: color ?? k.accent),
          ),
        ),
      ],
    );
  }
}

String pct(double v) => '${(v.clamp(0, 1) * 100).toStringAsFixed(1)}%';

/// Phone / narrow-window layout breakpoint (Material "compact" + "medium").
bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < 720;
