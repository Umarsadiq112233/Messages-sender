import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared look of the redesigned phone screens: blue header, white cards.
abstract final class MobileUi {
  static const blue = Color(0xFF2953CE);
  static const ink = Color(0xFF1F2740);
  static const muted = Color(0xFF69728A);
  static const line = Color(0xFFEAEDF4);
  static const bg = Color(0xFFF5F7FB);
  static const tint = Color(0xFFEDF3FD);

  static const gradient = LinearGradient(
    colors: [Color(0xFF2A51C4), Color(0xFF2E5AD0), Color(0xFF4474E0)],
    stops: [0, .55, 1],
  );

  static const shadow = [BoxShadow(color: Color(0x0D1F2740), blurRadius: 16, offset: Offset(0, 6))];
}

/// Blue rounded header that also covers the status bar.
class MobileHeader extends StatelessWidget {
  const MobileHeader({super.key, required this.title, this.subtitle, this.leading, this.action, this.bottom});
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? action;

  /// E.g. a search box, under the title.
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Container(
        decoration: const BoxDecoration(
          gradient: MobileUi.gradient,
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (leading != null) ...[leading!, const SizedBox(width: 12)],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              height: 1.25,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.4,
                            ),
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withValues(alpha: .84), fontSize: 12.5),
                            ),
                        ],
                      ),
                    ),
                    if (action != null) ...[const SizedBox(width: 10), action!],
                  ],
                ),
                if (bottom != null) ...[const SizedBox(height: 14), bottom!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// White rounded card with a hairline border and a soft shadow.
class MobileCard extends StatelessWidget {
  const MobileCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.onLongPress,
    this.selected = false,
  });
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: MobileUi.shadow),
      child: Material(
        color: selected ? MobileUi.tint : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: selected ? MobileUi.blue : MobileUi.line, width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Pill used for filters and quick choices.
class MobileChip extends StatelessWidget {
  const MobileChip({super.key, required this.label, required this.onTap, this.count, this.selected = false, this.icon});
  final String label;
  final String? count;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : MobileUi.ink;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? MobileUi.blue : Colors.white,
        shape: StadiumBorder(side: BorderSide(color: selected ? MobileUi.blue : MobileUi.line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: selected ? Colors.white : MobileUi.blue),
                  const SizedBox(width: 6),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: selected ? Colors.white.withValues(alpha: .22) : MobileUi.bg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      count!,
                      style: TextStyle(
                        color: selected ? Colors.white : MobileUi.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
