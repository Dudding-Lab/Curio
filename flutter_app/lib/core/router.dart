import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:curio/screens/auth/login_screen.dart';
import 'package:curio/core/appearance_screen.dart';
import 'package:curio/screens/households/household_list_screen.dart';
import 'package:curio/screens/collections/collections_list_screen.dart';
import 'package:curio/features/konvuela/presentation/konvuela_home_screen.dart';
import 'package:curio/features/konvuela/presentation/private_recovery_screen.dart';

final supabase = Supabase.instance.client;

final authStateProvider = StreamProvider<AuthState>((ref) {
  return supabase.auth.onAuthStateChange;
});

final routerProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authStateProvider);

  return GoRouter(
    initialLocation: '/login',
    redirect: (context, state) {
      final isLoggedIn = authState.value?.session != null;
      final isLoginRoute = state.matchedLocation == '/login';

      if (!isLoggedIn && !isLoginRoute) return '/login';
      if (isLoggedIn && isLoginRoute) return '/households';
      return null;
    },
    routes: [
      GoRoute(
        path: '/settings/appearance',
        builder: (context, state) {
          final id = supabase.auth.currentUser?.id;
          return id == null
              ? const LoginScreen()
              : AppearanceScreen(key: ValueKey(id), accountId: id);
        },
      ),
      GoRoute(
        path: '/konvuela',
        builder: (context, state) => const KonvuelaHomeScreen(),
      ),
      // This route deliberately does NOT open the user's local database
      // before offering recovery, or an empty v2 could be created first.
      GoRoute(
        path: '/konvuela/recovery',
        builder: (context, state) {
          final userId = supabase.auth.currentUser?.id;
          if (userId == null) {
            return const PrivateRecoveryScreen(userId: '');
          }
          return PrivateRecoveryScreen(
            key: ValueKey(userId),
            userId: userId,
          );
        },
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/households',
        builder: (context, state) => const HouseholdListScreen(),
        routes: [
          GoRoute(
            path: ':householdId/collections',
            builder: (context, state) {
              final householdId = state.pathParameters['householdId']!;
              final householdName = state.uri.queryParameters['name'];
              return CollectionsListScreen(
                householdId: householdId,
                householdName: householdName,
              );
            },
          ),
        ],
      ),
    ],
  );
});
