---
name: reelsmith-design-system
description: Reelsmith's UI design system — Astryx (github.com/meta/astryx, MIT) Neutral theme mapped to Flutter in lib/ui/tokens.dart and lib/app/theme.dart. Use whenever building or restyling any Reelsmith screen, widget, dialog, sheet, colour, spacing, radius, shadow, animation or typography, and when reviewing UI changes for consistency.
---

# Reelsmith design system (Astryx Neutral → Flutter)

Why: one visual language across desktop and phone, every value traceable to a
token, so redesigns are a token change rather than a hunt through features.

Specs first: `specs/index.md` → `specs/app/shell.md` (design system) or the feature spec;
read source only for the widgets those name, by line range; update spec + History row.

## Where things live
| What | File |
|---|---|
| Tokens: `Neutral` ramp, `Radii`, `Space`, `Motion`, `ControlSize`, `AppTokens` (semantic colours + shadows), `Tone`, `Elevation` | `lib/ui/tokens.dart` |
| Material theme built from tokens (`buildTheme(brightness, touch:)`) | `lib/app/theme.dart` |
| Primitives: `Surface`, `SectionCard`, `PageHeader`, `Field`, `Choice`, `StatusChip`, `StatusDot`, `Kbd`, `EmptyState`, `PercentBar`, `BrandMark`, `isCompact` | `lib/ui/widgets.dart` (re-exports tokens) |

Read colours with `AppTokens.of(context)` (`k.surface`, `k.textSecondary`, `k.focusRing`…).
Never write `Color(0x…)` in `lib/features/**` or `lib/app/app.dart`.
Exception: the video stage is always light-on-black (`Colors.white*` over video).

## Rules (from Astryx design docs)
- **Colour emphasis** — monochrome accent (`k.accent`: near-black / near-white) is the
  single primary emphasis per action group (one `FilledButton`). Secondary =
  `OutlinedButton`, tertiary = `TextButton`/`IconButton`. Status colour only for status
  (`StatusChip(tone:)`, `StatusDot`). Hover = `k.overlayHover`, pressed = `k.overlayPressed`.
- **Selection / focus** — a blue ring (`k.focusRing`, 1.5–2 px), never a shadow and never a
  heavy grey fill. Quiet fills (`k.overlayHover`) are fine for list rows.
- **Shape by role** — `Radii.inner` 6 (chips inside controls, posters), `element` 10
  (buttons, inputs, list rows, nav items), `container` 12 (cards, panels, video stage),
  `page` 28 (dialogs, bottom sheets), `pill` (badges, nav indicator). Nested corners stay
  concentric: inner radius = outer − padding.
- **Elevation is quiet** — `Surface(elevation: Elevation.low|med|high)` uses the Astryx
  two-drop shadows (inset white ring in dark mode). Layer order: body (`k.body`) →
  page surface (`k.surface`, low) → cards (border only) → menus/popovers (med) → dialogs (high).
- **Spacing** — 4 px scale `Space.s1…s12`; page padding `s6` desktop / `s4` phone;
  card padding `s4`; between fields `s3`–`s4`.
- **Type** — desktop base 14 px ratio 1.2; phone (`isCompact`) base 16 px ratio 1.1736
  (applied automatically by `MaterialApp.builder`). Use `textTheme` roles: page title
  `headlineSmall`, section `titleSmall`, body `bodyMedium`, meta `bodySmall`, labels
  `labelMedium`. Fonts: system (Segoe UI / Roboto) — Figtree is OFL and is not bundled.
- **Motion** — `Motion.fast` 125 ms for local feedback (hover, toggles, nav),
  `Motion.medium` 300 ms for reveals (player controls, progress), `Motion.slow` 700 ms
  only for large entrances. Curve `Motion.ease` (deceleration, no bounce). Always wrap
  durations in `Motion.of(context, d)` so reduce-motion is honoured. Hover reveals use
  `Motion.hoverDelay` / `Motion.hideDelay`.
- **Control rhythm** — controls in one row share height: `ControlSize.md` 36 desktop,
  `lg` 44 touch; touch targets ≥ 48 even when the visual is smaller.

## Interaction pitfalls (learned)
- **Gestures never wrap controls.** A `GestureDetector` with `onDoubleTap` holds every
  single tap inside it for the double-tap timeout (~300 ms), so buttons under it feel
  broken. Put tap/double-tap gestures on the content layer (video, canvas) only and keep
  controls as siblings in the `Stack`. Why: arena resolution waits for the double tap.
- **Size from text, not constants.** Anything that budgets pixels per label (rulers,
  chips in a row, time stamps) derives the budget from the resolved `TextStyle.fontSize`,
  because the touch type scale is larger than the desktop one.
- **Pages with shortcuts take focus.** The shell autofocuses for global shortcuts, so a
  page with its own keys calls `focusNode.requestFocus()` in a post-frame callback.
  Global `Ctrl+N` shortcuts still work because the page is a descendant.
- **Font family is pinned per platform** in `buildTheme` (Segoe UI / Roboto); never rely
  on the engine default, some Material widgets resolve their own label style.
- **Fullscreen = overlay entry + one view.** Render the video view in exactly one place;
  the page shows a placeholder while the overlay owns it, and `PopScope` turns system back
  into "exit fullscreen".

## Checklist for a UI change
1. Values from tokens/theme only; no new raw colours or radii.
2. Works at 412 dp and 1440 px (`isCompact`); widget tests at both sizes; no overflow.
3. Light and dark both readable (check `k.textSecondary` on `k.muted`).
4. One primary action per group; selection = ring.
5. Animations via `Motion.of`.
6. Update `specs/app/shell.md` or the feature spec + History row when structure changes.

## Visual check
Optional screenshot pass: render goldens with real fonts (load `C:/Windows/Fonts/segoeui*.ttf`
and Flutter's `materialicons-regular.otf` via `FontLoader`) and review the PNGs; keep the
script out of `test/` (it depends on local font paths). Reference shots: `docs/screenshots/`.
