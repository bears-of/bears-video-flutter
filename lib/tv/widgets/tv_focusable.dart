import 'dart:async';

import 'package:bears_video/common/widgets/app_vector_icon.dart';
import 'package:bears_video/tv/theme/tv_theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _tvFocusDuration = Duration(milliseconds: 150);
const _tvFocusCurve = Curves.easeOutCubic;

/// Core D-pad focusable surface for Bilibili-style 10-foot TV UI.
/// Uses crisp scale elevation, soft ambient shadow, remote activation keys,
/// and smooth scroll-into-view.
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    super.key,
    required this.builder,
    this.onPressed,
    this.onFocusChange,
    this.onKeyEvent,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.scaleOnFocus = 1.045,
    this.borderRadius = const BorderRadius.all(Radius.circular(10)),
    this.ensureVisibleAlignment = 0.35,
    this.ensureVisible = true,
    this.semanticLabel,
    this.selected = false,
  });

  final Widget Function(BuildContext context, bool isFocused) builder;
  final VoidCallback? onPressed;
  final ValueChanged<bool>? onFocusChange;
  final FocusOnKeyEventCallback? onKeyEvent;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final double scaleOnFocus;
  final BorderRadius borderRadius;
  final double ensureVisibleAlignment;
  final bool ensureVisible;
  final String? semanticLabel;
  final bool selected;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;
  bool _pressed = false;

  void _handleFocusChange(bool focused) {
    if (_focused != focused) {
      setState(() => _focused = focused);
    }
    if (focused && widget.ensureVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scrollable = Scrollable.maybeOf(context);
        if (scrollable == null) return;
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignment: widget.ensureVisibleAlignment,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: _tvFocusCurve,
            alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
          ),
        );
      });
    }
    widget.onFocusChange?.call(focused);
  }

  void _trigger() {
    if (!widget.enabled || widget.onPressed == null) return;
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : _tvFocusDuration;
    final scale = !widget.enabled
        ? 1.0
        : _pressed
        ? 0.97
        : _focused
        ? widget.scaleOnFocus
        : 1.0;

    return Semantics(
      button: widget.onPressed != null,
      enabled: widget.enabled,
      selected: widget.selected,
      focused: _focused,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        canRequestFocus: widget.enabled,
        onFocusChange: _handleFocusChange,
        onKeyEvent: (node, event) {
          if (widget.onKeyEvent != null) {
            final customResult = widget.onKeyEvent!(node, event);
            if (customResult != KeyEventResult.ignored) return customResult;
          }
          if (!widget.enabled || widget.onPressed == null) {
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.space ||
                  event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
            _trigger();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.enabled
              ? (_) => setState(() => _pressed = true)
              : null,
          onTapUp: widget.enabled
              ? (_) => setState(() => _pressed = false)
              : null,
          onTapCancel: widget.enabled
              ? () => setState(() => _pressed = false)
              : null,
          onTap: _trigger,
          child: AnimatedScale(
            scale: scale,
            duration: duration,
            curve: _tvFocusCurve,
            child: AnimatedContainer(
              duration: duration,
              curve: _tvFocusCurve,
              decoration: BoxDecoration(
                borderRadius: widget.borderRadius,
                boxShadow: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x7705060A),
                          blurRadius: 22,
                          offset: Offset(0, 10),
                        ),
                      ]
                    : null,
              ),
              child: widget.builder(context, _focused),
            ),
          ),
        ),
      ),
    );
  }
}

enum TvButtonVariant { primary, secondary, subtle, danger }

/// Bilibili-styled 10-foot pill/rounded action button with white focus ring.
class TvActionButton extends StatelessWidget {
  const TvActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = TvButtonVariant.secondary,
    this.autofocus = false,
    this.focusNode,
    this.height = 46,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    this.borderRadius = 999,
    this.onFocusChange,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppVectorIconData? icon;
  final TvButtonVariant variant;
  final bool autofocus;
  final FocusNode? focusNode;
  final double height;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(borderRadius);
    return TvFocusable(
      autofocus: autofocus,
      focusNode: focusNode,
      enabled: enabled,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: label,
      borderRadius: radius,
      scaleOnFocus: 1.04,
      builder: (context, focused) {
        final Color bg;
        final Color fg;
        final Color border;
        switch (variant) {
          case TvButtonVariant.primary:
            bg = TvColors.primary;
            fg = Colors.white;
            border = focused ? TvColors.focus : TvColors.primary;
          case TvButtonVariant.secondary:
            bg = focused ? TvColors.surfaceSelected : TvColors.surfaceElevated;
            fg = Colors.white;
            border = focused ? TvColors.focus : TvColors.border;
          case TvButtonVariant.subtle:
            bg = focused
                ? TvColors.surfaceElevated
                : TvColors.surface.withValues(alpha: 0.84);
            fg = focused ? Colors.white : TvColors.textSecondary;
            border = focused ? TvColors.focus : TvColors.borderSubtle;
          case TvButtonVariant.danger:
            bg = focused ? TvColors.danger : TvColors.dangerDark;
            fg = Colors.white;
            border = focused ? TvColors.focus : TvColors.danger;
        }
        return Container(
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: enabled ? bg : bg.withValues(alpha: 0.45),
            borderRadius: radius,
            border: Border.all(
              color: focused ? border : border.withValues(alpha: 0.72),
              width: focused ? 2.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                AppVectorIcon(icon!, size: 18, color: fg),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  color: enabled ? fg : fg.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Bilibili-styled D-pad pill chip (pink selected state + bright white focus frame).
class TvChoiceChip extends StatelessWidget {
  const TvChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.autofocus = false,
    this.focusNode,
    this.leadingIcon,
    this.trailingBadge,
    this.height = 40,
    this.minWidth,
    this.borderRadius = 8,
    this.onFocusChange,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;
  final bool autofocus;
  final FocusNode? focusNode;
  final AppVectorIconData? leadingIcon;
  final String? trailingBadge;
  final double height;
  final double? minWidth;
  final double borderRadius;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    return TvFocusable(
      autofocus: autofocus,
      focusNode: focusNode,
      selected: selected,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: label,
      borderRadius: radius,
      scaleOnFocus: 1.04,
      builder: (context, focused) {
        final bg = focused
            ? (selected ? TvColors.primary : TvColors.surfaceElevated)
            : selected
            ? TvColors.surfaceSelected
            : TvColors.surface;
        final borderColor = focused
            ? TvColors.focus
            : selected
            ? TvColors.primary
            : TvColors.borderSubtle;
        final textColor = focused
            ? Colors.white
            : selected
            ? TvColors.primary
            : TvColors.textSecondary;

        return ConstrainedBox(
          constraints: BoxConstraints(minWidth: minWidth ?? 0, minHeight: height),
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: Border.all(
                color: borderColor,
                width: focused
                    ? 2.5
                    : selected
                    ? 1.5
                    : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leadingIcon != null) ...[
                  AppVectorIcon(leadingIcon!, size: 15, color: textColor),
                  const SizedBox(width: 7),
                ] else if (selected) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: focused ? Colors.white : TvColors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: textColor),
                  ),
                ),
                if (trailingBadge != null && trailingBadge!.isNotEmpty) ...[
                  const SizedBox(width: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? Colors.white.withValues(alpha: 0.22)
                          : TvColors.primarySoft,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      trailingBadge!,
                      style: TextStyle(
                        fontSize: 11,
                        color: focused ? Colors.white : TvColors.primary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Bilibili TV style poster card:
/// - Clean 10px rounded cover artwork with crisp 2.5px white focus border
/// - Bottom translucent corner badge for episode remarks + pink resume bar
/// - Bounded-height safe (never overflows at any DPI or font scale)
class TvPosterCard extends StatelessWidget {
  const TvPosterCard({
    super.key,
    required this.title,
    required this.posterUrl,
    required this.onPressed,
    this.remarks = '',
    this.subtitle = '',
    this.badgeText = '',
    this.progress,
    this.width,
    this.aspectRatio = 0.72,
    this.autofocus = false,
    this.focusNode,
    this.onFocusChange,
  });

  final String title;
  final String posterUrl;
  final VoidCallback onPressed;
  final String remarks;
  final String subtitle;
  final String badgeText;
  final double? progress;
  final double? width;
  final double aspectRatio;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final card = TvFocusable(
      autofocus: autofocus,
      focusNode: focusNode,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: title,
      scaleOnFocus: 1.05,
      borderRadius: BorderRadius.circular(10),
      builder: (context, focused) {
        Widget buildPosterBox() {
          return Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: TvColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: focused ? TvColors.focus : TvColors.borderSubtle,
                width: focused ? 2.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _TvNetworkPoster(url: posterUrl),
                if (badgeText.isNotEmpty)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: TvColors.primary,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        badgeText,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                if (remarks.isNotEmpty || progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(9, 20, 9, 7),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x000A0B0F),
                            Color(0xD90A0B0F),
                          ],
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (remarks.isNotEmpty)
                            Text(
                              remarks,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                color: TvColors.textPrimary,
                              ),
                            ),
                          if (progress != null) ...[
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value: progress!.clamp(0.0, 1.0),
                                minHeight: 3.5,
                                backgroundColor: Colors.white24,
                                color: TvColors.primary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final boundedHeight = constraints.hasBoundedHeight;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: boundedHeight ? MainAxisSize.max : MainAxisSize.min,
              children: [
                if (boundedHeight)
                  Expanded(child: buildPosterBox())
                else
                  AspectRatio(aspectRatio: aspectRatio, child: buildPosterBox()),
                const SizedBox(height: 7),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.25,
                    color: focused ? Colors.white : TvColors.textPrimary,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.25,
                      color: focused ? TvColors.primary : TvColors.textSecondary,
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );

    if (width != null) {
      return SizedBox(width: width, child: card);
    }
    return card;
  }
}

class _TvNetworkPoster extends StatelessWidget {
  const _TvNetworkPoster({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    if (url.trim().isEmpty) {
      return const _TvPosterFallback();
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, _) => const ColoredBox(color: TvColors.surface),
      errorWidget: (_, _, _) => const _TvPosterFallback(),
    );
  }
}

class _TvPosterFallback extends StatelessWidget {
  const _TvPosterFallback();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: TvColors.surface,
      child: Center(
        child: AppVectorIcon(
          AppVectorIcons.film,
          size: 32,
          color: TvColors.textMuted,
        ),
      ),
    );
  }
}

/// D-pad navigable confirmation dialog for destructive TV actions.
Future<bool> showTvConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = '确认',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: TvColors.overlayScrim,
    builder: (dialogContext) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(
            color: TvColors.rail,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: TvColors.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 22,
                      color: TvColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.5,
                      color: TvColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TvActionButton(
                        label: cancelLabel,
                        autofocus: true,
                        variant: TvButtonVariant.secondary,
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                      ),
                      const SizedBox(width: 14),
                      TvActionButton(
                        label: confirmLabel,
                        variant: destructive
                            ? TvButtonVariant.danger
                            : TvButtonVariant.primary,
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  return result ?? false;
}

/// Clean floating TV status banner (non-intrusive, bottom-centered).
void showTvNotice(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: TvColors.surfaceElevated,
        elevation: 8,
        margin: const EdgeInsets.fromLTRB(120, 0, 120, 28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: const BorderSide(color: TvColors.border),
        ),
        duration: const Duration(seconds: 2),
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: TvColors.textPrimary),
        ),
      ),
    );
}
