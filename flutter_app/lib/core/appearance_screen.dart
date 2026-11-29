import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'appearance_preferences.dart';
import 'theme.dart';

class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key, required this.accountId});
  final String accountId;

  String _label(BrandPalette palette) => switch (palette) {
        BrandPalette.petrol => 'Petrol (Standard)',
        BrandPalette.blue => 'Blau',
        BrandPalette.violet => 'Violett',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceProvider(accountId));
    final controller = ref.read(appearanceProvider(accountId).notifier);
    final preferences = state.preferences;
    final enabled = !state.loading && !state.saving && !state.syncing && !state.loadFailed;
    final brightness = Theme.of(context).brightness;
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen · Darstellung')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Farbpalette', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final palette in BrandPalette.values)
                Card(
                  child: ListTile(
                    enabled: enabled,
                    selected: palette == preferences.palette,
                    leading: Semantics(
                      excludeSemantics: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final role in ['primary', 'background', 'text'])
                            Container(
                              width: 18,
                              height: 32,
                              color: brandColors[(palette, brightness)]![role],
                            ),
                        ],
                      ),
                    ),
                    title: Text(_label(palette)),
                    trailing: palette == preferences.palette
                        ? const Icon(Icons.check_circle_outline)
                        : const Icon(Icons.circle_outlined),
                    onTap: enabled
                        ? () => controller.update(preferences.copyWith(palette: palette))
                        : null,
                  ),
                ),
              const SizedBox(height: 24),
              Text('Darstellungsmodus', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final entry in const {
                ThemeMode.system: 'Systemeinstellung',
                ThemeMode.light: 'Hell',
                ThemeMode.dark: 'Dunkel',
              }.entries)
                ListTile(
                  enabled: enabled,
                  title: Text(entry.value),
                  selected: preferences.mode == entry.key,
                  trailing: Icon(preferences.mode == entry.key
                      ? Icons.check_circle_outline : Icons.circle_outlined),
                  onTap: enabled
                      ? () => controller.update(preferences.copyWith(mode: entry.key))
                      : null,
                ),
              const SizedBox(height: 24),
              if (state.loading || state.saving || state.syncing) const LinearProgressIndicator(),
              if (state.loadFailed) ...[
                const Text('Darstellung konnte nicht geladen werden.'),
                TextButton(onPressed: controller.load, child: const Text('Erneut laden')),
              ],
              if (state.saveFailed) ...[
                const Text('Änderung ist aktiv, konnte aber nicht lokal gespeichert werden.'),
                TextButton(
                  onPressed: enabled ? () => controller.update(preferences) : null,
                  child: const Text('Erneut speichern'),
                ),
              ],
              if (appearanceSyncEnabled) ...[
                Text(state.pendingCount == 0
                    ? 'Keine lokal ausstehenden Änderungen.'
                    : '${state.pendingCount} Änderung(en) warten auf Abgleich.'),
                if (state.syncFailed)
                  const Text('Abgleich nicht möglich. Die lokalen Einstellungen bleiben erhalten.'),
                TextButton(
                  onPressed: enabled && !state.saveFailed ? controller.sync : null,
                  child: const Text('Jetzt abgleichen'),
                ),
              ] else
                const Text('Die Darstellung wird für dieses Konto auf diesem Gerät gespeichert. Geräteübergreifender Abgleich ist noch nicht aktiviert.'),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: enabled
                    ? () => controller.update(const AppearancePreferences())
                    : null,
                child: const Text('Auf Standard zurücksetzen'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
