import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../domain/habitos/habito_models.dart';
import 'habitos_remote_data_source.dart';

class FirestoreHabitosRemoteDataSource implements HabitosRemoteDataSource {
  final FirebaseFirestore _firestore;

  FirestoreHabitosRemoteDataSource(this._firestore);

  @override
  Future<List<RemoteHabitoDoc>> fetchAllHabitos(String uid) async {
    final snapshot = await _firestore
        .collection('users')
        .doc(uid)
        .collection('habitos')
        .get();

    return snapshot.docs
        .map((doc) => RemoteHabitoDoc(id: doc.id, data: doc.data()))
        .toList();
  }

  @override
  Future<void> upsertHabitoDia(String uid, HabitoDiaRecord record) async {
    await _firestore
        .collection('users')
        .doc(uid)
        .collection('habitos')
        .doc(record.fecha)
        .set(record.toFirestorePayload());
  }

  @override
  Future<void> upsertHabitoMeta(
    String uid, {
    required String freezeActivoDesde,
    required String actualizadoEn,
  }) async {
    await _firestore
        .collection('users')
        .doc(uid)
        .collection('habitos')
        .doc(HabitosRemoteDataSource.metaDocId)
        .set({
      'freeze_activo_desde': freezeActivoDesde,
      'actualizado_en': actualizadoEn,
    });
  }
}
