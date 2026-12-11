import 'package:flutter/material.dart';

import 'app_actions.dart';

class AppActionTile extends StatelessWidget {
  const AppActionTile({
    super.key,
    required this.action,
    required this.onTap,
    this.icon = Icons.chevron_right,
    this.trailing,
  });

  final AppActionSpec action;
  final VoidCallback? onTap;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Semantics(
    identifier: action.id,
    child: Card(
      child: ListTile(
        key: ValueKey(action.id),
        enabled: onTap != null,
        minVerticalPadding: 14,
        leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text(
          action.label,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(action.description),
        trailing: trailing ?? const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    ),
  );
}
