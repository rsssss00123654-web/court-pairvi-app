import 'package:flutter/material.dart';

/// A shared confirmation keeps labels and dismissal behavior consistent while
/// leaving the actual record/reminder transaction with its owning screen.
Future<bool> confirmDelete(BuildContext context, {
  required String title,
  required String message,
}) async => await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
  title: Text(title), content: Text(message),
  actions: [
    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('रद्द करें')),
    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('हटाएँ')),
  ],
)) ?? false;
