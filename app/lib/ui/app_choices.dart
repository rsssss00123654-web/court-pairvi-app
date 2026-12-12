import 'package:flutter/material.dart';

/// Labels may change; values and field identifiers remain stable for saved data,
/// accessibility and the reviewed AI form contract.
class AppChoiceOption<T> {
  const AppChoiceOption({
    required this.value,
    required this.label,
    this.description,
    this.enabled = true,
  });

  final T value;
  final String label;
  final String? description;
  final bool enabled;
}

class AppChoiceGroup<T> extends StatelessWidget {
  const AppChoiceGroup({
    super.key,
    required this.id,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.allowClear = false,
    this.helperText,
    this.errorText,
  });

  final String id, label;
  final List<AppChoiceOption<T>> options;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final bool allowClear;
  final String? helperText, errorText;

  bool _fitsTwoColumns(BuildContext context, double width) {
    if (options.length < 2 || width < 320 || !width.isFinite) return false;
    final style = _choiceLabelStyle(context);
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler.scale(style.fontSize ?? 14) > 18) return false;
    final textWidth = (width - 8) / 2 - 48;
    for (final option in options) {
      // Explanations keep a full row; a compact choice must fit on one line.
      if ((option.description?.trim().isNotEmpty ?? false) ||
          option.label.contains('\n'))
        return false;
      final painter = TextPainter(
        text: TextSpan(text: option.label, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        locale: Localizations.maybeLocaleOf(context),
      )..layout();
      final fits = painter.width <= textWidth;
      painter.dispose();
      if (!fits) return false;
    }
    return true;
  }

  Widget _option(AppChoiceOption<T> option) => _ChoiceTile<T>(
    id: id,
    groupLabel: label,
    option: option,
    selected: value == option.value,
    exclusive: true,
    onTap: onChanged == null || !option.enabled
        ? null
        : () => onChanged!(
            allowClear && value == option.value ? null : option.value,
          ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _ChoiceHeading(label: label, helperText: helperText ?? 'एक विकल्प चुनें'),
      // The finite preferred width supports AlertDialog intrinsic measurement;
      // incoming constraints still determine the actual option column width.
      SizedBox(
        width: MediaQuery.sizeOf(context).width,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!_fitsTwoColumns(context, constraints.maxWidth)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final option in options) _option(option)],
              );
            }
            final width = (constraints.maxWidth - 8) / 2;
            return Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final option in options)
                  SizedBox(width: width, child: _option(option)),
              ],
            );
          },
        ),
      ),
      if (errorText != null) _ChoiceError(errorText!),
    ],
  );
}

class AppMultiChoiceGroup<T> extends StatelessWidget {
  const AppMultiChoiceGroup({
    super.key,
    required this.id,
    required this.label,
    required this.options,
    required this.values,
    required this.onChanged,
    this.helperText,
  });

  final String id, label;
  final List<AppChoiceOption<T>> options;
  final Set<T> values;
  final ValueChanged<Set<T>>? onChanged;
  final String? helperText;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _ChoiceHeading(
        label: label,
        helperText:
            helperText ?? 'एक या अधिक विकल्प चुनें; टिक हटाकर चयन बदलें',
      ),
      for (final option in options)
        _ChoiceTile<T>(
          id: id,
          groupLabel: label,
          option: option,
          selected: values.contains(option.value),
          exclusive: false,
          onTap: onChanged == null || !option.enabled
              ? null
              : () {
                  final next = Set<T>.of(values);
                  if (!next.add(option.value)) next.remove(option.value);
                  onChanged!(next);
                },
        ),
    ],
  );
}

/// Short choices stay visible. Long lists use a searchable, labelled tick list
/// instead of a small overflowing dropdown. Cancel never changes the value.
class AppChoiceField<T> extends StatelessWidget {
  const AppChoiceField({
    super.key,
    required this.id,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.allowClear = false,
    this.helperText,
    this.errorText,
    this.inlineLimit = 6,
  });

  final String id, label;
  final List<AppChoiceOption<T>> options;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final bool allowClear;
  final String? helperText, errorText;
  final int inlineLimit;

  Future<void> _choose(BuildContext context) async {
    final result = await showModalBottomSheet<_ChoiceResult<T>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _ChoiceSheet<T>(
        id: id,
        label: label,
        options: options,
        value: value,
        allowClear: allowClear,
      ),
    );
    if (result != null && context.mounted) onChanged?.call(result.value);
  }

  @override
  Widget build(BuildContext context) {
    if (options.length <= inlineLimit) {
      return AppChoiceGroup<T>(
        id: id,
        label: label,
        options: options,
        value: value,
        onChanged: onChanged,
        allowClear: allowClear,
        helperText: helperText,
        errorText: errorText,
      );
    }
    final selected = options.where((option) => option.value == value);
    final current = selected.isEmpty
        ? (value == null ? 'विकल्प चुनें' : value.toString())
        : selected.first.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChoiceHeading(label: label, helperText: helperText),
        Semantics(
          identifier: id,
          child: OutlinedButton.icon(
            key: ValueKey('$id.open'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onChanged == null ? null : () => _choose(context),
            icon: Icon(value == null ? Icons.checklist : Icons.check_circle),
            label: Text('$current · बदलें / चुनें'),
          ),
        ),
        if (errorText != null) _ChoiceError(errorText!),
      ],
    );
  }
}

class _ChoiceResult<T> {
  const _ChoiceResult(this.value);
  final T? value;
}

class _ChoiceSheet<T> extends StatefulWidget {
  const _ChoiceSheet({
    required this.id,
    required this.label,
    required this.options,
    required this.value,
    required this.allowClear,
  });
  final String id, label;
  final List<AppChoiceOption<T>> options;
  final T? value;
  final bool allowClear;

  @override
  State<_ChoiceSheet<T>> createState() => _ChoiceSheetState<T>();
}

class _ChoiceSheetState<T> extends State<_ChoiceSheet<T>> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches = widget.options.where(
      (option) => '${option.label} ${option.description ?? ''} ${option.value}'
          .toLowerCase()
          .contains(_query.trim().toLowerCase()),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
        // Use the whole available height when typing. Applying a .85 factor
        // before the keyboard inset can otherwise leave no scroll viewport.
        return SizedBox(
          height: keyboardInset > 0
              ? constraints.maxHeight
              : constraints.maxHeight * .85,
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboardInset),
            child: ListView(
              key: ValueKey('${widget.id}.list'),
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.label,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      key: ValueKey('${widget.id}.cancel'),
                      tooltip: 'बिना बदलाव वापस जाएँ',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const Text('एक विकल्प पर टिक लगाएँ'),
                const SizedBox(height: 12),
                TextField(
                  key: ValueKey('${widget.id}.search'),
                  decoration: const InputDecoration(
                    labelText: 'विकल्प खोजें',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (text) => setState(() => _query = text),
                ),
                if (widget.allowClear)
                  TextButton(
                    key: ValueKey('${widget.id}.clear'),
                    onPressed: () =>
                        Navigator.pop(context, _ChoiceResult<T>(null)),
                    child: const Text('चयन हटाएँ'),
                  ),
                const SizedBox(height: 8),
                if (matches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('इस नाम से कोई विकल्प नहीं मिला।'),
                  ),
                for (final option in matches)
                  _ChoiceTile<T>(
                    id: widget.id,
                    groupLabel: widget.label,
                    option: option,
                    selected: widget.value == option.value,
                    exclusive: true,
                    onTap: option.enabled
                        ? () => Navigator.pop(
                            context,
                            _ChoiceResult<T>(option.value),
                          )
                        : null,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ChoiceHeading extends StatelessWidget {
  const _ChoiceHeading({required this.label, this.helperText});
  final String label;
  final String? helperText;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        if (helperText != null)
          Text(helperText!, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

TextStyle _choiceLabelStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium!
        .copyWith(fontWeight: FontWeight.w600);

class _ChoiceError extends StatelessWidget {
  const _ChoiceError(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

class _ChoiceTile<T> extends StatelessWidget {
  const _ChoiceTile({
    required this.id,
    required this.groupLabel,
    required this.option,
    required this.selected,
    required this.exclusive,
    required this.onTap,
  });
  final String id, groupLabel;
  final AppChoiceOption<T> option;
  final bool selected, exclusive;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = onTap == null
        ? colors.onSurfaceVariant
        : colors.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        key: ValueKey('$id.option.${option.value}'),
        identifier: '$id.option.${option.value}',
        label: '$groupLabel, ${option.label}',
        hint: option.description,
        checked: selected,
        inMutuallyExclusiveGroup: exclusive,
        enabled: onTap != null,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Material(
            color: selected ? colors.primaryContainer : colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: selected ? colors.primary : colors.outlineVariant,
                width: selected ? 1.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        selected
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        size: 20,
                        color: selected
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              option.label,
                              style: _choiceLabelStyle(context)
                                  .copyWith(color: foreground),
                            ),
                            if (option.description != null)
                              Text(
                                option.description!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
