import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:malistock_pro/app/providers/active_container_provider.dart';
import 'package:malistock_pro/app/providers/repository_providers.dart';
import 'package:malistock_pro/core/constants/db_constants.dart';
import 'package:malistock_pro/core/container/active_container_context.dart';
import 'package:malistock_pro/core/container/recuperation_service.dart';
import 'package:malistock_pro/core/container/temp_workspace_service.dart';
import 'package:malistock_pro/data/local/database.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String racine;
  _FakePathProvider(this.racine);
  @override
  Future<String?> getApplicationDocumentsPath() async => p.join(racine, 'doc');
  @override
  Future<String?> getTemporaryPath() async => p.join(racine, 'tmp');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory racine;
  late File mstk;
  late ProviderContainer c;

  setUp(() async {
    racine = await Directory.systemTemp.createTemp('recuperation_');
    Directory(p.join(racine.path, 'tmp')).createSync();
    PathProviderPlatform.instance = _FakePathProvider(racine.path);
    mstk = File(p.join(racine.path, 'boutique.mstk'));
    c = ProviderContainer();
  });
  tearDown(() async {
    await c.read(activeContainerProvider.notifier).fermer();
    c.dispose();
    ActiveContainerContext.definir(null);
    await racine.delete(recursive: true);
  });

  ActiveContainerNotifier notifier() =>
      c.read(activeContainerProvider.notifier);
  Future<void> ajouterClient(String nom) => c
      .read(databaseProvider)
      .clientsDao
      .createClient(ClientsCompanion.insert(nom: nom));
  Future<List<String>> clients() async =>
      (await c.read(databaseProvider).select(c.read(databaseProvider).clients).get())
          .map((x) => x.nom)
          .toList();

  test('fermer enregistre les opérations des dernières secondes', () async {
    await notifier().creerNouveau(mstk);
    await ajouterClient('Awa');
    await notifier().fermer();
    await notifier().ouvrir(mstk);
    expect(await clients(), contains('Awa'));
  });

  test('sauvegarde auto malgré des écritures qui ne s\'arrêtent jamais',
      () async {
    await notifier().creerNouveau(mstk);
    await ajouterClient('debut');
    final avant = mstk.lastModifiedSync();
    final fin = DateTime.now().add(const Duration(seconds: 14));
    var i = 0;
    while (DateTime.now().isBefore(fin)) {
      await ajouterClient('c${i++}');
      await Future.delayed(const Duration(milliseconds: 500));
    }
    expect(mstk.lastModifiedSync().isAfter(avant), isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('coupure brutale : opérations conservées puis récupérées', () async {
    await notifier().creerNouveau(mstk);
    await ajouterClient('enregistre');
    // Laisse arriver le signal d'écriture de Drift (asynchrone).
    await Future.delayed(const Duration(milliseconds: 100));
    await notifier().sauvegarder();
    final travail = c.read(activeContainerProvider)!.dossierTravail;
    expect(RecuperationService.estModifie(travail), isFalse);
    // Le .mstk tel qu'il serait resté sur le disque après la coupure.
    final etatDisque = File(p.join(racine.path, 'etat_disque.mstk'));
    await notifier().enregistrerCopie(etatDisque);

    await ajouterClient('avant coupure');
    await Future.delayed(const Duration(milliseconds: 100));
    expect(RecuperationService.estModifie(travail), isTrue);

    // Simule ce que laisse une coupure : une copie du dossier de travail
    // et de son témoin, alors que le .mstk n'a pas la dernière opération.
    final orphelin = await TempWorkspaceService.creerDossier();
    File(p.join(travail.path, DbConstants.dbFileName))
        .copySync(p.join(orphelin.path, DbConstants.dbFileName));
    RecuperationService.marquerModifie(orphelin, mstk.path);
    await notifier().fermer();
    etatDisque.copySync(mstk.path);

    await TempWorkspaceService.nettoyerDossiersOrphelins();
    expect(orphelin.existsSync(), isTrue);

    await notifier().ouvrir(mstk);
    expect(await clients(), isNot(contains('avant coupure')));
    final sessions = await notifier().sessionsInterrompues();
    expect(sessions, hasLength(1));

    final copie = await notifier().recupererSession(sessions.single);
    expect(File(copie).existsSync(), isTrue);
    expect(await clients(), containsAll(['enregistre', 'avant coupure']));
    expect(await notifier().sessionsInterrompues(), isEmpty);
    expect(orphelin.existsSync(), isFalse);
  });
}
