import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers/repository_providers.dart';
import '../../../app/providers/session_provider.dart';
import '../../../domain/entities/caisse.dart';

/// Caisse ouverte de l'utilisateur connecté, ou `null`.
final maCaisseProvider =
    FutureProvider.autoDispose<CaisseSessionEntity?>((ref) async {
  final user = ref.watch(sessionProvider);
  if (user == null) return null;
  return ref.watch(caisseRepositoryProvider).getCaisseOuverte(user.id);
});

/// Jour affiché dans la vue de l'administrateur.
final jourCaissesProvider =
    StateProvider.autoDispose<DateTime>((ref) => DateTime.now());

final caissesDuJourProvider =
    FutureProvider.autoDispose<List<CaisseSessionEntity>>((ref) => ref
        .watch(caisseRepositoryProvider)
        .getCaissesDuJour(ref.watch(jourCaissesProvider)));

final caissesOublieesProvider =
    FutureProvider.autoDispose<List<CaisseSessionEntity>>(
        (ref) => ref.watch(caisseRepositoryProvider).getCaissesOubliees());
