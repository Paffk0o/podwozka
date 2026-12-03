import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podwozka_api/podwozka_api.dart';
import 'package:podwozka_core/podwozka_core.dart';

import '../providers/place_search.dart';

/// Full-screen address search. Pops with the chosen [Place] (or null).
class PlaceSearchScreen extends ConsumerStatefulWidget {
  const PlaceSearchScreen({
    required this.title,
    this.label = 'Szukaj adresu',
    this.onUseMyLocation,
    super.key,
  });

  /// Hint inside the field.
  final String title;

  /// Label above the field („Skąd?” / „Dokąd?”).
  final String label;

  /// Shown as the first option when choosing the pickup.
  final VoidCallback? onUseMyLocation;

  @override
  ConsumerState<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends ConsumerState<PlaceSearchScreen> {
  final _query = TextEditingController();
  bool _resolving = false;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _choose(PlaceSuggestion suggestion) async {
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final place = await ref.read(placeSearchProvider.notifier).choose(suggestion);
      if (mounted) Navigator.of(context).pop(place);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _resolving = false;
          _error = apiErrorMessage(e);
        });
      }
    }
  }

  void _clear() {
    _query.clear();
    ref.read(placeSearchProvider.notifier).onQueryChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(placeSearchProvider);
    final error = _error ?? search.error;
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.xxs, Space.xs, Space.md, Space.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: BackButton(onPressed: () => Navigator.of(context).maybePop()),
                  ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: _query,
                      builder: (context, _) => PodwozkaTextField(
                        controller: _query,
                        label: widget.label,
                        hint: widget.title,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onChanged: ref.read(placeSearchProvider.notifier).onQueryChanged,
                        suffixIcon: _query.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Wyczyść',
                                icon: const Icon(Icons.close),
                                onPressed: _clear,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Always present (only hidden): keeps the layout still while loading.
            Visibility.maintain(
              visible: search.loading || _resolving,
              child: const LinearProgressIndicator(),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: Space.md),
                children: [
                  if (widget.onUseMyLocation != null)
                    PodwozkaListItem(
                      icon: Icons.my_location,
                      title: 'Moja obecna lokalizacja',
                      accent: true,
                      onTap: () {
                        widget.onUseMyLocation!();
                        Navigator.of(context).pop();
                      },
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.md),
                      child: InlineMessage(error, kind: InlineMessageKind.error),
                    ),
                  if (search.tooShort && search.query.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(Space.md),
                      child: Text('Wpisz co najmniej 3 znaki.', style: hint),
                    ),
                  if (!search.tooShort &&
                      !search.loading &&
                      search.results.isEmpty &&
                      error == null)
                    Padding(
                      padding: const EdgeInsets.all(Space.md),
                      child: Text(
                        'Nic nie znaleźliśmy. Spróbuj wpisać miejscowość i ulicę.',
                        style: hint,
                      ),
                    ),
                  for (final suggestion in search.results)
                    PodwozkaListItem(
                      icon: Icons.place,
                      title: suggestion.primaryText,
                      subtitle: suggestion.secondaryText == null
                          ? null
                          : Text(suggestion.secondaryText!),
                      onTap: _resolving ? null : () => _choose(suggestion),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
