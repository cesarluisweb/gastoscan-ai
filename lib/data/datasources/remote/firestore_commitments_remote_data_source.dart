import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../domain/commitments/commitment_models.dart';
import 'commitments_remote_data_source.dart';

class FirestoreCommitmentsRemoteDataSource implements CommitmentsRemoteDataSource {
  final FirebaseFirestore _firestore;

  FirestoreCommitmentsRemoteDataSource(this._firestore);

  @override
  Future<List<RemoteCommitmentDoc>> fetchAllGastosFijos(String uid) async {
    final snapshot = await _firestore
        .collection('users')
        .doc(uid)
        .collection('gastos_fijos')
        .get();

    return snapshot.docs
        .map((doc) => RemoteCommitmentDoc(id: doc.id, data: doc.data()))
        .toList();
  }

  @override
  Future<void> upsertGastoFijo(String uid, GastoFijoModel model) async {
    await _firestore
        .collection('users')
        .doc(uid)
        .collection('gastos_fijos')
        .doc(model.uuid)
        .set(model.toFirestoreMap());
  }

  @override
  Future<List<RemoteCommitmentDoc>> fetchAllOcurrencias(String uid) async {
    final snapshot = await _firestore
        .collection('users')
        .doc(uid)
        .collection('gastos_fijos_ocurrencias')
        .get();

    return snapshot.docs
        .map((doc) => RemoteCommitmentDoc(id: doc.id, data: doc.data()))
        .toList();
  }

  @override
  Future<void> upsertOcurrencia(String uid, GastoFijoOcurrenciaModel model) async {
    await _firestore
        .collection('users')
        .doc(uid)
        .collection('gastos_fijos_ocurrencias')
        .doc(model.clave)
        .set(model.toFirestoreMap());
  }
}
