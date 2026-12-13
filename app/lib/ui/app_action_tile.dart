import 'package:flutter/material.dart';

import 'app_actions.dart';

class AppActionTile extends StatelessWidget {
  const AppActionTile({
    super.key,
    required this.action,
    required this.onTap,
    this.icon = Icons.chevron_right,
    this.trailing,
    this.compact = false,
    this.highlight = false,
  });

  final AppActionSpec action;
  final VoidCallback? onTap;
  final IconData icon;
  final Widget? trailing;
  final bool compact;
  final bool highlight;

  /// Give dashboard columns enough width for a whole Hindi word. Labels are
  /// measured with the same font and accessibility scale as the visible tile.
  static double minimumWidth(BuildContext context, AppActionSpec action) {
    final theme = Theme.of(context).textTheme;
    final title = theme.bodyMedium!.copyWith(fontWeight: FontWeight.w600);
    final titleWidth = _widestWord(context, action.label, title) + 52;
    final descriptionWidth =
        _widestWord(context, action.description, theme.bodySmall!) + 24;
    return [
      156.0,
      titleWidth,
      descriptionWidth,
    ].reduce((previous, width) => previous > width ? previous : width);
  }

  static double _widestWord(
    BuildContext context,
    String text,
    TextStyle style,
  ) {
    var width = 0.0;
    for (final word in text.split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout();
      if (painter.width > width) width = painter.width;
      painter.dispose();
    }
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final titleStyle = text.bodyMedium!.copyWith(
      fontWeight: FontWeight.w600,
      color: onTap == null ? colors.onSurfaceVariant : highlight ? colors.onPrimaryContainer : colors.onSurface,
    );
    final largeText =
        MediaQuery.textScalerOf(context).scale(titleStyle.fontSize ?? 14) > 18;
    final leading = Icon(
      icon,
      size: 22,
      color: onTap == null ? colors.onSurfaceVariant : colors.primary,
    );
    final title = Text(action.label, style: titleStyle);
    return Semantics(
      identifier: action.id,
      button: true,
      enabled: onTap != null,
      label: action.label,
      hint: action.description,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Card(
          color: highlight ? colors.primaryContainer : null,
          margin: EdgeInsets.symmetric(vertical: compact ? 2 : 4),
          child: InkWell(
            key: ValueKey(action.id),
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: compact ? const EdgeInsets.all(10) : const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (largeText && !compact) ...[
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: leading,
                      ),
                      const SizedBox(height: 4),
                      title,
                      if (trailing != null)
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: trailing!,
                        ),
                    ] else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          leading,
                          const SizedBox(width: 8),
                          Expanded(child: title),
                          if (trailing != null) ...[
                            const SizedBox(width: 8),
                            trailing!,
                          ],
                        ],
                      ),
                    if (!compact && action.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        action.description,
                        style: text.bodySmall!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
