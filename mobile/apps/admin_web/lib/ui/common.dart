import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_core/podwozka_core.dart';

/// Loading spinner / Polish error with „Spróbuj ponownie” / data.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({required this.value, required this.onRetry, required this.data, super.key});

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) data;

  @override
  Widget build(BuildContext context) {
    final current = value;
    if (current.hasValue) return data(current.requireValue);
    if (current.hasError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(apiErrorMessage(current.error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Spróbuj ponownie')),
          ],
        ),
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// Page header used by every section.
class SectionHeader extends StatelessWidget {
  const SectionHeader({required this.title, this.trailing, super.key});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
    child: Row(
      children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
        ?trailing,
      ],
    ),
  );
}

/// „1–25 z 130” with previous / next buttons.
class PaginationBar extends StatelessWidget {
  const PaginationBar({
    required this.offset,
    required this.limit,
    required this.total,
    required this.onPage,
    super.key,
  });

  final int offset;
  final int limit;
  final int total;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final first = total == 0 ? 0 : offset + 1;
    final last = (offset + limit).clamp(0, total);
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text('$first–$last z $total'),
        IconButton(
          tooltip: 'Poprzednia strona',
          icon: const Icon(Icons.chevron_left),
          onPressed: offset > 0 ? () => onPage((offset - limit).clamp(0, total)) : null,
        ),
        IconButton(
          tooltip: 'Następna strona',
          icon: const Icon(Icons.chevron_right),
          onPressed: offset + limit < total ? () => onPage(offset + limit) : null,
        ),
      ],
    );
  }
}

/// Label + value row in details panels.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 180,
          child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );
}
