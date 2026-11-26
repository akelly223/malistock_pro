import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers/active_container_provider.dart';
import '../../../core/services/backup_service.dart';

/// Sauvegardes chiffrées (`.mstkbak`) du fichier ouvert, les plus
/// récentes en premier.
final backupListProvider = FutureProvider.autoDispose<List<File>>((ref) async {
  final container = ref.watch(activeContainerProvider);
  if (container == null) return [];
  return BackupService.listerSauvegardes(container.cheminFichier);
});
