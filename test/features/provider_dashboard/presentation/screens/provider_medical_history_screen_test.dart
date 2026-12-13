import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:med_super/core/di/core_providers.dart';
import 'package:med_super/core/network/interceptors/logging_interceptor.dart';
import 'package:med_super/core/network/interceptors/response_envelope_interceptor.dart';
import 'package:med_super/features/auth/domain/entities/user.dart';
import 'package:med_super/features/auth/domain/entities/user_role.dart';
import 'package:med_super/features/auth/presentation/controllers/session_provider.dart';
import 'package:med_super/features/provider_dashboard/domain/entities/patient.dart';
import 'package:med_super/features/provider_dashboard/domain/usecases/get_provider_patients_usecase.dart';
import 'package:med_super/features/provider_dashboard/presentation/controllers/provider_dashboard_providers.dart';
import 'package:med_super/features/provider_dashboard/presentation/screens/provider_medical_history_screen.dart';
import 'package:med_super/features/provider_dashboard/presentation/screens/provider_patient_detail_screen.dart';

import '../../../../helpers/pump_localized_widget.dart';

const _patient = Patient(
  patientId: 'fixture-patient',
  patientName: 'حساب اختباري',
  patientPhone: '+201000000000',
);
const _path = '/v1/doctors/me/patients/fixture-patient/medical-history';

class _Session extends SessionController {
  _Session([this.role = UserRole.doctor]);

  final UserRole role;

  @override
  Future<Session?> build() async => Session(
    user: User(
      id: 'fixture-doctor',
      phone: '+201000000001',
      roles: [role],
      activeRole: role,
    ),
    onboardingComplete: true,
    passwordComplete: true,
  );

  void signOut() => state = const AsyncData<Session?>(null);
}

class _Transport {
  final seen = <RequestOptions>[];
  Map<String, dynamic>? note;
  int? listError;
  bool conflict = false;

  Dio get dio => Dio(BaseOptions(baseUrl: 'https://staging.example.test'))
    ..interceptors.add(ResponseEnvelopeInterceptor())
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          seen.add(request);
          final method = request.method;
          final denied = method == 'GET' ? listError : (conflict ? 409 : null);
          if (denied != null) {
            if (conflict && method != 'GET') {
              note = {...note!, 'title': 'التعديل الأحدث', 'version': 2};
            }
            handler.reject(
              DioException.badResponse(
                statusCode: denied,
                requestOptions: request,
                response: Response(requestOptions: request, statusCode: denied),
              ),
            );
            return;
          }
          if (method == 'POST' || method == 'PATCH') {
            final body = request.data as Map<String, dynamic>;
            note = {
              'id': 'fixture-record',
              'title': body['title'],
              'notes': body['notes'],
              'createdAt': '2026-10-10T10:00:00Z',
              'updatedAt': '2026-10-10T10:01:00Z',
              'version': method == 'POST' ? 1 : 2,
            };
          } else if (method == 'DELETE') {
            note = null;
          }
          final data = method == 'GET'
              ? {
                  'items': [?note],
                  'nextCursor': null,
                }
              : note;
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              statusCode: method == 'POST'
                  ? 201
                  : (method == 'DELETE' ? 204 : 200),
              data: method == 'DELETE' ? null : {'success': true, 'data': data},
            ),
            true,
          );
        },
      ),
    );
}

Future<void> _pump(
  WidgetTester tester,
  _Transport transport, {
  UserRole role = UserRole.doctor,
  Locale locale = const Locale('ar'),
  bool fromPatientCard = false,
}) async {
  final dio = transport.dio;
  addTearDown(() => dio.close(force: true));
  await pumpLocalizedWidget(
    tester,
    fromPatientCard
        ? const ProviderPatientDetailScreen(patient: _patient)
        : const ProviderMedicalHistoryScreen(
            patient: _patient,
            doctorAccountId: 'fixture-doctor',
          ),
    startLocale: locale,
    overrides: [
      sessionControllerProvider.overrideWith(() => _Session(role)),
      dioProvider.overrideWithValue(dio),
      providerPatientsDataProvider.overrideWith(
        (ref) async => const ProviderPatientsData(
          patients: [_patient],
          appointmentsByPatientId: {},
        ),
      ),
    ],
  );
  tester.view.physicalSize = const Size(320, 750);
  // Routes mounted by the localization helper can start Dio requests inside
  // its real async zone. Let those futures complete before using fake-clock
  // pumpAndSettle against the indeterminate progress bar.
  await tester.runAsync(() async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump(const Duration(milliseconds: 15));
      if (!tester.any(find.byType(LinearProgressIndicator))) break;
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _addNote(WidgetTester tester) async {
  await _tap(tester, 'إضافة ملاحظة طبية');
  await tester.enterText(
    find.byKey(const Key('medical-history-title')),
    '  متابعة اختبارية  ',
  );
  await tester.enterText(
    find.byKey(const Key('medical-history-notes')),
    '  تفاصيل اصطناعية  ',
  );
  await _tap(tester, 'حفظ');
}

void main() {
  testWidgets('doctor can create, edit and confirm delete at 320px RTL', (
    tester,
  ) async {
    final transport = _Transport();
    await _pump(tester, transport, fromPatientCard: true);
    expect(transport.seen, isEmpty);
    expect(find.text('حساب اختباري'), findsOneWidget);
    await _tap(tester, 'التاريخ المرضي');
    expect(find.text('لا توجد ملاحظات طبية مسجّلة بعد.'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('التاريخ المرضي'))),
      TextDirection.rtl,
    );
    await _addNote(tester);
    final create = transport.seen.singleWhere((r) => r.method == 'POST');
    expect(create.path, _path);
    expect(create.data, {
      'title': 'متابعة اختبارية',
      'notes': 'تفاصيل اصطناعية',
    });
    expect(create.extra[LoggingInterceptor.sensitiveRequestKey], true);

    await _tap(tester, 'متابعة اختبارية');
    expect(find.text('تفاصيل اصطناعية'), findsOneWidget);
    await _tap(tester, 'تعديل');
    await tester.enterText(
      find.byKey(const Key('medical-history-title')),
      'متابعة معدّلة',
    );
    await _tap(tester, 'حفظ');
    final update = transport.seen.singleWhere((r) => r.method == 'PATCH');
    expect(update.path, '$_path/fixture-record');
    expect((update.data as Map)['version'], 1);

    await _tap(tester, 'متابعة معدّلة');
    await _tap(tester, 'حذف');
    expect(transport.seen.where((r) => r.method == 'DELETE'), isEmpty);
    await _tap(tester, 'تأكيد الحذف');
    final delete = transport.seen.singleWhere((r) => r.method == 'DELETE');
    expect(delete.path, '$_path/fixture-record');
    expect(delete.queryParameters, {'version': 2});
    expect(find.text('لا توجد ملاحظات طبية مسجّلة بعد.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not request or expose history for an assistant', (
    tester,
  ) async {
    final transport = _Transport();
    await _pump(
      tester,
      transport,
      role: UserRole.clinicStaff,
      locale: const Locale('en'),
    );
    expect(transport.seen, isEmpty);
    expect(find.text('Add a medical note'), findsNothing);
    expect(
      find.text(
        'Medical history is unavailable for this account or app environment.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('disabled staging response is explicit and retryable', (
    tester,
  ) async {
    final transport = _Transport()..listError = 503;
    await _pump(tester, transport);
    expect(
      find.text('السجل غير متاح لهذا الحساب أو لم يُفعّل في هذه النسخة.'),
      findsOneWidget,
    );
    expect(find.text('إضافة ملاحظة طبية'), findsNothing);
    transport.listError = null;
    await _tap(tester, 'إعادة المحاولة');
    expect(find.text('إضافة ملاحظة طبية'), findsOneWidget);
  });

  testWidgets('stale version refreshes; signout discards the open draft', (
    tester,
  ) async {
    final transport = _Transport();
    await _pump(tester, transport);
    await _addNote(tester);
    await _tap(tester, 'متابعة اختبارية');
    await _tap(tester, 'تعديل');
    transport.conflict = true;
    await _tap(tester, 'حفظ');
    expect(
      find.text('تغيّرت الملاحظة أو حُذفت. راجع السجل المحدّث قبل المتابعة.'),
      findsOneWidget,
    );
    expect(find.text('التعديل الأحدث'), findsOneWidget);
    expect(find.byKey(const Key('medical-history-notes')), findsNothing);
    await _tap(tester, 'إضافة ملاحظة طبية');
    await tester.enterText(
      find.byKey(const Key('medical-history-notes')),
      'مسودة لا تبقى بعد الخروج',
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProviderMedicalHistoryScreen)),
    );
    (container.read(sessionControllerProvider.notifier) as _Session).signOut();
    await tester.pumpAndSettle();
    expect(find.text('مسودة لا تبقى بعد الخروج'), findsNothing);
    expect(find.text('التعديل الأحدث'), findsNothing);
  });
}
