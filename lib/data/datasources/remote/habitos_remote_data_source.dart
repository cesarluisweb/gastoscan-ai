import '../../../domain/habitos/habito_models.dart';

class RemoteHabitoDoc {
  final String id;
  final Map<String, dynamic> data;

  const RemoteHabitoDoc({required this.id, required this.data});
}

/// Contrato abstracto para la persistencia remota de hábitos en `/users/{uid}/habitos`.
abstract class HabitosRemoteDataSource {
  static const String metaDocId = 'meta';

  Future<List<RemoteHabitoDoc>> fetchAllHabitos(String uid);
  Future<void> upsertHabitoDia(String uid, HabitoDiaRecord record);
  Future<void> upsertHabitoMeta(
    String uid, {
    required String freezeActivoDesde,
    required String actualizadoEn,
  });
}
