import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:curio/screens/auth/login_screen.dart';
import 'package:curio/screens/households/household_list_screen.dart';
import 'package:curio/screens/collections/collections_list_screen.dart';
import 'package:curio/screens/items/collection_items_screen.dart';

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
            routes: [
              GoRoute(
                path: ':collectionId/items',
                builder: (context, state) => CollectionItemsScreen(
                  householdId: state.pathParameters['householdId']!,
                  collectionId: state.pathParameters['collectionId']!,
                  collectionName: state.uri.queryParameters['collectionName'],
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
