import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show HttpMethod;

import '../../core/backend.dart';
import '../../core/providers.dart';

class MyIdDocument {
  const MyIdDocument({this.idMasked, required this.hasFront, required this.hasBack});
  final String? idMasked;
  final bool hasFront, hasBack;

  bool get complete => idMasked != null && hasFront && hasBack;

  factory MyIdDocument.fromJson(Map<String, dynamic> j) => MyIdDocument(
        idMasked: j['idMasked'] as String?,
        hasFront: j['hasFront'] as bool? ?? false,
        hasBack: j['hasBack'] as bool? ?? false,
      );
}

/// The signed-in tenant's own Aadhaar. Files go through the id-document Edge Function; the storage bucket
/// itself is closed to the app.
class MyIdRepository {
  MyIdRepository(this.api);
  final Backend api;

  Future<MyIdDocument> get() async => MyIdDocument.fromJson(await api.rpc<Map<String, dynamic>>('my_id_document'));

  Future<void> setLast4(String last4) => api.rpc('set_my_id_last4', {'p_id_last4': last4});

  Future<void> upload(String side, String path) async {
    final file = await http.MultipartFile.fromPath('file', path);
    await api.function('id-document', query: {'side': side}, files: [file]);
  }

  /// A link to the tenant's own upload that works for 5 minutes.
  Future<String> viewUrl(String side) async {
    final res = await api.function('id-document', method: HttpMethod.get, query: {'side': side});
    return (res as Map)['url'] as String;
  }
}

final myIdRepositoryProvider = Provider((ref) => MyIdRepository(ref.watch(backendProvider)));

final myIdProvider = FutureProvider.autoDispose((ref) => ref.watch(myIdRepositoryProvider).get());
