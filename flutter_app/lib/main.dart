import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:curio/core/router.dart';
import 'package:curio/core/theme.dart';
import 'package:curio/core/appearance_preferences.dart';
import 'package:curio/features/konvuela/data/offline_factory.dart';
import 'package:curio/features/konvuela/data/private_database_work_gate.dart';
import 'package:curio/features/konvuela/data/private_account_lifecycle.dart';
import 'package:curio/features/konvuela/presentation/konvuela_home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['Inter'], await rootBundle.loadString('fonts/inter/OFL.txt'),
    );
  });

  await Supabase.initialize(
    url: const String.fromEnvironment('SUPABASE_URL'),
    publishableKey: const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY',
      defaultValue: String.fromEnvironment('SUPABASE_ANON_KEY')),
  );

  runApp(const ProviderScope(child: CurioApp()));
}

class CurioApp extends ConsumerStatefulWidget {
  const CurioApp({super.key});

  @override
  ConsumerState<CurioApp> createState() => _CurioAppState();
}

class _CurioAppState extends ConsumerState<CurioApp> {
  late final PrivateAccountLifecycle _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = PrivateAccountLifecycle(
      initialAccountId: Supabase.instance.client.auth.currentUser?.id,
      closeAccount: closeKonvuelaOfflineDatabase,
      beginRetirement: (accountId) {
        // Admission closes synchronously on auth change, not in a later
        // microtask after provider invalidation or a queued close call.
        unawaited(
          PrivateDatabaseWorkRegistry.forAccount(accountId).sealAndDrain(),
        );
      },
      invalidatePrivateProviders: () {
        if (!mounted) return;
        // Invalidate all account-scoped snapshots before the old DB closes.
        ref.invalidate(localKonvuelaStoreProvider);
        ref.invalidate(localPersonalItemsProvider);
        ref.invalidate(localPersonalCollectionsProvider);
        ref.invalidate(pendingSyncCountProvider);
        ref.invalidate(cloudPreviewProvider);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AuthState>>(authStateProvider, (_, next) {
      if (next is AsyncData<AuthState>) {
        // Sign-out, replacement sign-in and session expiration all retire
        // the previous local account. Token refresh is a no-op. On shutdown
        // failure the native gate quarantines the old handle.
        unawaited(_lifecycle
            .onAuthenticatedAccount(next.value.session?.user.id)
            .catchError((Object _) {
          // No private values or credentials may be printed from cleanup.
          // Further local access is already refused by the database gate.
        }));
      }
    });

    final accountId = ref.watch(authStateProvider).asData?.value.session?.user.id;
    final appearance = ref.watch(appearanceProvider(accountId)).preferences;
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Konvuela',
      theme: AppTheme.build(appearance.palette, Brightness.light),
      darkTheme: AppTheme.build(appearance.palette, Brightness.dark),
      themeMode: appearance.mode,
      themeAnimationDuration: WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations
          ? Duration.zero : BrandMotion.normal,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
    );
  }
}
