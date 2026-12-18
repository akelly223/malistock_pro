import 'dart:ffi';
import 'dart:io';

/// Empêche Windows de mettre le PC admin en veille tant que des postes
/// vendeurs peuvent en dépendre : en veille, plus personne ne peut
/// vendre. L'écran, lui, peut toujours s'éteindre.
abstract final class MaintienEveil {
  static const _continu = 0x80000000;
  static const _systemeRequis = 0x00000001;

  static void activer(bool actif) {
    if (!Platform.isWindows) return;
    try {
      DynamicLibrary.open('kernel32.dll')
          .lookupFunction<Uint32 Function(Uint32), int Function(int)>(
              'SetThreadExecutionState')(
        actif ? _continu | _systemeRequis : _continu,
      );
    } catch (_) {}
  }
}
