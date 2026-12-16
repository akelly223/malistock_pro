import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers/active_container_provider.dart';
import '../../../app/providers/poste_vendeur_provider.dart';
import '../../../app/providers/repository_providers.dart';

/// Vérifie si un compte administrateur existe déjà (premier lancement
/// de l'application = aucun utilisateur en base).
final hasAdminProvider = FutureProvider<bool>((ref) async {
  // Rien d'ouvert (le temps de revenir à l'accueil) : ne pas lire la base,
  // cela créerait un dossier de données vide à l'ancien emplacement.
  if (ref.watch(activeContainerProvider) == null &&
      ref.watch(posteVendeurProvider) == null) {
    return true;
  }
  final repo = ref.watch(authRepositoryProvider);
  return repo.hasAnyAdmin();
});
