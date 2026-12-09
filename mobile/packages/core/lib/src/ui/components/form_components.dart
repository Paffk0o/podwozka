import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tokens.dart';

/// Form field with the label above the box (clearer than a floating label). Figma „Text field”.
/// Error text comes from the validator and is shown under the box.
class PodwozkaTextField extends StatefulWidget {
  const PodwozkaTextField({
    required this.label,
    this.controller,
    this.hint,
    this.prefixText,
    this.helper,
    this.validator,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.textInputAction,
    this.autofillHints,
    this.onFieldSubmitted,
    this.onChanged,
    this.autofocus = false,
    this.maxLength,
    this.maxLines = 1,
    this.suffixIcon,
    this.inputFormatters,
    this.enabled = true,
    this.obscureText = false,
    super.key,
  });

  final String label;
  final bool enabled;

  /// Hides the text (passwords).
  final bool obscureText;
  final TextEditingController? controller;
  final String? hint;
  final String? prefixText;
  final String? helper;
  final FormFieldValidator<String>? validator;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onFieldSubmitted;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final int? maxLength;
  final int maxLines;
  final Widget? suffixIcon;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<PodwozkaTextField> createState() => _PodwozkaTextFieldState();
}

class _PodwozkaTextFieldState extends State<PodwozkaTextField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: _focus.hasFocus ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: widget.controller,
          focusNode: _focus,
          enabled: widget.enabled,
          obscureText: widget.obscureText,
          autofocus: widget.autofocus,
          keyboardType: widget.keyboardType,
          textCapitalization: widget.textCapitalization,
          textInputAction: widget.textInputAction,
          autofillHints: widget.autofillHints,
          validator: widget.validator,
          onFieldSubmitted: widget.onFieldSubmitted,
          onChanged: widget.onChanged,
          maxLength: widget.maxLength,
          maxLines: widget.maxLines,
          inputFormatters: widget.inputFormatters,
          style: theme.textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixText: widget.prefixText,
            suffixIcon: widget.suffixIcon,
            helperText: widget.helper,
            helperMaxLines: 3,
            helperStyle: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// Eye icon for a password field: toggles between hidden and visible text.
class PasswordVisibilityButton extends StatelessWidget {
  const PasswordVisibilityButton({required this.obscured, required this.onPressed, super.key});

  final bool obscured;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: obscured ? 'Pokaż hasło' : 'Ukryj hasło',
    icon: Icon(obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined),
    onPressed: onPressed,
  );
}

/// Drop-down with the label above the box, same look as [PodwozkaTextField].
class PodwozkaDropdownField<T> extends StatelessWidget {
  const PodwozkaDropdownField({
    required this.label,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.validator,
    super.key,
  });

  final String label;
  final T? initialValue;
  final List<DropdownMenuItem<T>> items;

  /// null disables the field.
  final ValueChanged<T?>? onChanged;
  final FormFieldValidator<T>? validator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<T>(
          initialValue: initialValue,
          items: items,
          onChanged: onChanged,
          validator: validator,
          style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurface),
        ),
      ],
    );
  }
}

enum AddressKind { pickup, destination }

/// Tile that opens the address search. Pickup = primary `trip_origin`, destination = error
/// `place` (like the map pins). Figma „Address field”.
class AddressField extends StatelessWidget {
  const AddressField({
    required this.kind,
    required this.label,
    required this.placeholder,
    required this.onTap,
    this.value,
    super.key,
  });

  final AddressKind kind;
  final String label;
  final String? value;
  final String placeholder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isPickup = kind == AddressKind.pickup;
    return Semantics(
      button: true,
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.lg),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.md, Space.sm),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: isPickup ? scheme.primaryContainer : scheme.errorContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPickup ? Icons.trip_origin : Icons.place,
                      color: isPickup ? scheme.primary : scheme.error,
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          value ?? placeholder,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: value == null ? scheme.onSurfaceVariant : scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  const Icon(Icons.search),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Radio-style payment method tile. [enabled] false = „wkrótce” (not available yet).
/// Figma „Payment option”.
class PaymentOption extends StatelessWidget {
  const PaymentOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: selected ? scheme.secondaryContainer : scheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.lg),
            side: selected
                ? BorderSide(color: scheme.primary, width: 2)
                : BorderSide(color: scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
                child: Row(
                  children: [
                    Icon(icon),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleMedium),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Space.sm),
                    Icon(
                      selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                      color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    ),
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

/// One option of a [PillSegmentedControl].
class PillSegment<T> {
  const PillSegment({required this.value, required this.label, this.icon});

  final T value;

  /// Optional leading icon (the earnings switch has none).
  final IconData? icon;
  final String label;
}

/// Two-or-more option switch in a pill (Figma „Segmented button”): „Teraz” / „Na później”.
class PillSegmentedControl<T> extends StatelessWidget {
  const PillSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<PillSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Radii.full),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Space.xxs),
        child: Row(
          children: [
            for (final segment in segments)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: segment.value == selected,
                  child: Material(
                    color: segment.value == selected ? scheme.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(Radii.full),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onChanged(segment.value),
                      child: SizedBox(
                        height: 48,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (segment.icon != null) ...[
                                Icon(
                                  segment.icon,
                                  size: 20,
                                  color: segment.value == selected
                                      ? scheme.onPrimary
                                      : scheme.onSurface,
                                ),
                                const SizedBox(width: Space.xs),
                              ],
                              Flexible(
                                child: Text(
                                  segment.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: segment.value == selected
                                        ? scheme.onPrimary
                                        : scheme.onSurface,
                                  ),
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
          ],
        ),
      ),
    );
  }
}

/// Bottom panel over a map (Figma „Bottom sheet”): top corners 28 px, 32×4 handle, shadow.
/// [child] scrolls when taller than [maxHeightFactor] of [availableHeight] (the screen when
/// null — prefer [MapWithSheet], which passes the real room left for the panel); [footer]
/// stays pinned.
class PodwozkaSheet extends StatelessWidget {
  const PodwozkaSheet({
    required this.child,
    this.footer,
    this.maxHeightFactor = 0.7,
    this.availableHeight,
    super.key,
  });

  final Widget child;
  final Widget? footer;
  final double maxHeightFactor;

  /// Height the panel may be a share of; the screen height when null.
  final double? availableHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: (availableHeight ?? MediaQuery.sizeOf(context).height) * maxHeightFactor,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.xl)),
          boxShadow: const [
            BoxShadow(color: Color(0x29000000), offset: Offset(0, -4), blurRadius: 16),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: Space.xs, bottom: Space.sm),
                child: Center(
                  child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: Space.md),
                  child: child,
                ),
              ),
              if (footer == null)
                const SizedBox(height: Space.lg)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.lg),
                  child: footer,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A map filling the screen with a [PodwozkaSheet] at the bottom. The panel's cap is a share of
/// the room this widget gets (not of the whole screen), so the column never overflows when the
/// body is smaller than the screen (keyboard open on a screen above, small phones).
class MapWithSheet extends StatelessWidget {
  const MapWithSheet({
    required this.map,
    required this.child,
    this.footer,
    this.maxHeightFactor = 0.8,
    super.key,
  });

  final Widget map;
  final Widget child;
  final Widget? footer;
  final double maxHeightFactor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        Expanded(child: map),
        PodwozkaSheet(
          maxHeightFactor: maxHeightFactor,
          availableHeight: constraints.maxHeight,
          footer: footer,
          child: child,
        ),
      ],
    ),
  );
}

/// List row (search results, lists): leading icon, title, optional subtitle, min. 64 px,
/// divider underneath. Figma „List item”.
class PodwozkaListItem extends StatelessWidget {
  const PodwozkaListItem({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.accent = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Primary-coloured action row (e.g. „Moja obecna lokalizacja”).
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.sm),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent ? scheme.primary : null),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: accent ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                  if (subtitle != null)
                    DefaultTextStyle(
                      style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
                      child: subtitle!,
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}
