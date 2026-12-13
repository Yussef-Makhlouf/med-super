import 'package:dio/dio.dart';
import 'package:med_super/core/constants/api_paths.dart';
import 'package:med_super/core/network/interceptors/logging_interceptor.dart';

class MedicalHistoryRecord {
  const MedicalHistoryRecord({
    required this.id,
    required this.title,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
    required this.version,
  });

  factory MedicalHistoryRecord.fromJson(Map<String, dynamic> data) =>
      MedicalHistoryRecord(
        id: data['id'] as String,
        title: data['title'] as String,
        notes: data['notes'] as String,
        createdAt: DateTime.parse(data['createdAt'] as String),
        updatedAt: DateTime.parse(data['updatedAt'] as String),
        version: data['version'] as int,
      );

  final String id;
  final String title;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int version;
}

class MedicalHistoryPage {
  const MedicalHistoryPage(this.records, this.nextCursor);

  final List<MedicalHistoryRecord> records;
  final String? nextCursor;
}

/// Remote only. Do not route clinical content into preferences, local caches,
/// the offline outbox or telemetry. The server owns all access decisions.
class MedicalHistoryRemote {
  const MedicalHistoryRemote(this._dio, this.patientId);

  final Dio _dio;
  final String patientId;

  String get _path =>
      '${ApiPaths.doctorMe}/patients/${Uri.encodeComponent(patientId)}/medical-history';

  Options get _options =>
      Options(extra: {LoggingInterceptor.sensitiveRequestKey: true});

  Future<MedicalHistoryPage> list(CancelToken cancel, {String? cursor}) async {
    final result = await _dio.get<Map<String, dynamic>>(
      _path,
      queryParameters: {'cursor': ?cursor},
      options: _options,
      cancelToken: cancel,
    );
    final data = result.data!;
    return MedicalHistoryPage(
      (data['items'] as List<dynamic>)
          .map(
            (item) =>
                MedicalHistoryRecord.fromJson(item as Map<String, dynamic>),
          )
          .toList(growable: false),
      data['nextCursor'] as String?,
    );
  }

  Future<void> save({
    required String title,
    required String notes,
    required CancelToken cancel,
    MedicalHistoryRecord? previous,
  }) async {
    final Response<Map<String, dynamic>> result;
    if (previous == null) {
      result = await _dio.post<Map<String, dynamic>>(
        _path,
        data: {'title': title, 'notes': notes},
        options: _options,
        cancelToken: cancel,
      );
    } else {
      result = await _dio.patch<Map<String, dynamic>>(
        '$_path/${Uri.encodeComponent(previous.id)}',
        data: {'title': title, 'notes': notes, 'version': previous.version},
        options: _options,
        cancelToken: cancel,
      );
    }
    final saved = MedicalHistoryRecord.fromJson(result.data!);
    if (saved.title != title ||
        saved.notes != notes ||
        (previous != null &&
            (saved.id != previous.id || saved.version <= previous.version))) {
      throw const FormatException('Unexpected medical history response');
    }
  }

  Future<void> delete(MedicalHistoryRecord record, CancelToken cancel) async {
    final result = await _dio.delete<void>(
      '$_path/${Uri.encodeComponent(record.id)}',
      queryParameters: {'version': record.version},
      options: _options,
      cancelToken: cancel,
    );
    if (result.statusCode != 204) {
      throw const FormatException('Unexpected medical history delete response');
    }
  }
}
