part of 'case_form_screen.dart';

class _CaseDateTile extends StatelessWidget {
  const _CaseDateTile({required this.id, required this.label,
    required this.ctrl, this.onPick, this.onClear});
  final String id, label;
  final TextEditingController ctrl;
  final VoidCallback? onPick, onClear;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ListTile(
            key: ValueKey('case.$id'),
            shape: RoundedRectangleBorder(side: BorderSide(color: Theme.of(context).colorScheme.outline), borderRadius: BorderRadius.circular(12)),
            title: Text(label),
            subtitle: Text(ctrl.text.isEmpty ? 'तारीख़ चुनें' : AppConstants.formatDisplayDate(ctrl.text)),
            trailing: const Icon(Icons.calendar_today),
            onTap: onPick,
          ),
          if (ctrl.text.isNotEmpty)
            Align(alignment: Alignment.centerRight, child: TextButton(
              key: ValueKey('case.$id.clear'),
              onPressed: onClear,
              child: const Text('तारीख हटाएँ'),
            )),
        ]),
      );

}
