import '../../../domain/commitments/commitment_models.dart';

class RemoteCommitmentDoc {
  final String id;
  final Map<String, dynamic> data;

  const RemoteCommitmentDoc({required this.id, required this.data});
}

/// Contrato abstracto para la persistencia remota de gastos fijos y ocurrencias
/// en `/users/{uid}/gastos_fijos` y `/users/{uid}/gastos_fijos_ocurrencias`.
abstract class CommitmentsRemoteDataSource {
  Future<List<RemoteCommitmentDoc>> fetchAllGastosFijos(String uid);
  Future<void> upsertGastoFijo(String uid, GastoFijoModel model);

  Future<List<RemoteCommitmentDoc>> fetchAllOcurrencias(String uid);
  Future<void> upsertOcurrencia(String uid, GastoFijoOcurrenciaModel model);
}
