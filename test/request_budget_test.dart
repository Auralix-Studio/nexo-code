import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nexo/core/error_handler.dart';
import 'package:nexo/core/errors.dart';
import 'package:nexo/core/secret_store.dart';
import 'package:nexo/core/storage.dart';
import 'package:nexo/data/app_store.dart';
import 'package:nexo/data/local/cache_manager.dart';
import 'package:nexo/data/remote/intranet_client.dart';
import 'package:nexo/data/remote/sigma_client.dart';
import 'package:nexo/data/repositories/idiomas_repository.dart';
import 'package:nexo/data/repositories/intranet_repository.dart';
import 'package:nexo/data/repositories/sigma_repository.dart';
import 'package:nexo/data/services/connectivity_service.dart';
import 'package:nexo/data/services/session.dart';
import 'package:nexo/domain/models.dart';
import 'package:nexo/domain/unified_models.dart';

class _Online extends Fake implements ConnectivityService {
  @override
  bool get hasInternet => true;
  @override
  bool get firstCheckCompleted => true;
}

class _NoSession extends Fake implements SessionService {}

class _Wifi extends Fake implements Connectivity {
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream.empty();
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.wifi,
  ];
}

class _EmptyCache extends Fake implements CacheManager {
  @override
  Future<DateTime?> updatedAtFor(String operation) async => null;
  @override
  Future<Student?> getStudent() async => null;
  @override
  Future<void> saveStudent(Student value) async {}
  @override
  Future<List<Term>?> getPeriodos() async => null;
  @override
  Future<void> savePeriodos(List<Term> periodos) async {}
  @override
  Future<List<ScheduleClass>?> getHorario() async => null;
  @override
  Future<void> saveHorario(List<ScheduleClass> clases) async {}
  @override
  Future<List<TermAverage>?> getPromedios() async => null;
  @override
  Future<void> savePromedios(List<TermAverage> promedios) async {}
  @override
  Future<List<Payment>?> getPagos() async => null;
  @override
  Future<void> savePagos(List<Payment> pagos) async {}
  @override
  Future<List<ReportCardCourse>?> getBoleta(
    String year,
    String periodo,
  ) async => null;
  @override
  Future<void> saveBoleta(
    String year,
    String periodo,
    List<ReportCardCourse> boleta,
  ) async {}
  @override
  Future<void> clearAll() async {}
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppStorage.init(secrets: MemorySecretStore());
  });

  group('SIGMA auth directa', () {
    test('401 en login lanza InvalidCredentialsException', () async {
      final client = SigmaClient(
        transport: MockClient(
          (_) async => http.Response(
            jsonEncode({'success': false, 'mensaje': 'Clave incorrecta'}),
            401,
          ),
        ),
      );
      final repo = SigmaRepository(client);
      await expectLater(
        repo.login('U00001A', 'bad'),
        throwsA(isA<InvalidCredentialsException>()),
      );
    });

    test(
      '400 con success:false en login lanza InvalidCredentialsException',
      () async {
        final client = SigmaClient(
          transport: MockClient(
            (_) async => http.Response(
              jsonEncode({'success': false, 'mensaje': 'Usuario inexistente'}),
              400,
            ),
          ),
        );
        final repo = SigmaRepository(client);
        await expectLater(
          repo.login('NOBODY', 'bad'),
          throwsA(isA<InvalidCredentialsException>()),
        );
      },
    );

    test(
      'un 401 tardío tras rotar token reintenta sin reautenticar otra vez',
      () async {
        var reauths = 0;
        final late401 = Completer<http.Response>();
        var first = true;
        final client = SigmaClient(
          transport: MockClient((req) {
            if (req.headers['Authorization'] == 'Bearer tok-new') {
              return Future.value(
                http.Response(jsonEncode({'success': true, 'data': []}), 200),
              );
            }
            if (first) {
              first = false;
              return late401.future;
            }
            return Future.value(http.Response('{}', 401));
          }),
        )..setToken('tok-old');

        client.reauthenticate = () async {
          reauths++;
          client.setToken('tok-new');
          return ReauthOutcome.refreshed;
        };

        final slow = client.get<List<dynamic>>(
          'Recursos/ListarPublicaciones',
          decode: (raw) => raw is List ? raw : const [],
        );
        await _settle();
        await client.get<List<dynamic>>(
          'Recursos/ListarPublicaciones',
          decode: (raw) => raw is List ? raw : const [],
        );
        late401.complete(http.Response('{}', 401));
        await slow;
        expect(reauths, 1);
      },
    );
  });

  group('Intranet directa', () {
    test('HTTP 503 HTML lanza ServerException y conserva cookies', () async {
      final client = IntranetClient(
        transport: MockClient(
          (_) async => http.Response(
            '<html><body>503 Service Unavailable</body></html>',
            503,
            headers: const {'retry-after': '5'},
          ),
        ),
      )..importCookies('PHPSESSID=keep-me');

      await expectLater(
        client.postJsonList('consultarPeriodosMatriculados', const {}),
        throwsA(
          isA<ServerException>()
              .having((e) => e.status, 'status', 503)
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(seconds: 5),
              ),
        ),
      );
      expect(client.isLoggedIn, isTrue);
      expect(client.exportCookies(), contains('PHPSESSID=keep-me'));
    });

    test(
      'periodosMatriculados ordena del más reciente al más antiguo y marca el más nuevo activo',
      () async {
        final client = IntranetClient(
          transport: MockClient(
            (_) async => http.Response(
              jsonEncode([
                ['2025', '1'],
                ['2026', '2'],
                ['2026', '1'],
              ]),
              200,
            ),
          ),
        )..importCookies('PHPSESSID=ok');

        final repo = IntranetRepository(client);
        final terms = await repo.periodosMatriculados();
        expect(terms.map((t) => '${t.year}-${t.number}'), [
          '2026-2',
          '2026-1',
          '2025-1',
        ]);
        expect(terms.first.isActive, isTrue);
        expect(terms.where((t) => t.isActive), hasLength(1));
      },
    );
  });

  group('reintentos', () {
    late ErrorHandler handler;
    setUp(() {
      handler = ErrorHandler(connectivity: _Online(), session: _NoSession());
    });

    Future<int> attemptsFor(Object error) async {
      var attempts = 0;
      await expectLater(
        handler.withFallback<int>(
          remote: () async {
            attempts++;
            throw error;
          },
          cached: () async => null,
          operationName: 'op',
        ),
        throwsA(anything),
      );
      return attempts;
    }

    test('timeout: no se reintenta y avisa al diagnóstico', () async {
      var reported = 0;
      handler.onNetworkError = () => reported++;
      expect(await attemptsFor(const TimeoutException('lento')), 1);
      expect(reported, 1);
    });

    test('504 y auth_unavailable: no se reintentan', () async {
      expect(await attemptsFor(const ServerException('g', status: 504)), 1);
      expect(await attemptsFor(const AuthUnavailableException()), 1);
    });

    test('Retry-After largo: no se reintenta', () async {
      expect(
        await attemptsFor(
          const ServerException(
            'x',
            status: 503,
            retryAfter: Duration(seconds: 30),
          ),
        ),
        1,
      );
    });

    test('500 transitorio: un reintento respetando Retry-After', () async {
      final watch = Stopwatch()..start();
      expect(
        await attemptsFor(
          const ServerException('x', status: 500, retryAfter: Duration.zero),
        ),
        2,
      );
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 200)));
    });

    test('backoff exponencial con jitter', () {
      for (var seed = 0; seed < 50; seed++) {
        final r = Random(seed);
        final first = ErrorHandler.retryDelay(1, random: r).inMilliseconds;
        final second = ErrorHandler.retryDelay(2, random: r).inMilliseconds;
        expect(first, inInclusiveRange(250, 750));
        expect(second, inInclusiveRange(500, 1500));
      }
    });
  });

  group('inicio y TTL directos', () {
    late List<String> hits;
    late AppStore store;
    late DateTime now;

    setUp(() async {
      hits = [];
      now = DateTime(2026, 11, 26, 10);
      await AppStorage.instance.setAuthenticatedSession(
        token: 'tok-A',
        account: 'U00001A',
        password: 'pw',
      );
      await AppStorage.instance.setIntranetSession('PHPSESSID=ok', 'U00001A');

      final transport = MockClient((req) async {
        final host = req.url.host;
        final path = req.url.path;
        hits.add('$host$path');

        if (host.contains('intranet.upla.edu.pe')) {
          if (path.contains('consultarPeriodosMatriculados')) {
            return http.Response(
              jsonEncode([
                ['2026', '2'],
              ]),
              200,
            );
          }
          if (path.contains('consultarPensiones')) {
            return http.Response(jsonEncode([]), 200);
          }
          return http.Response(jsonEncode([]), 200);
        }
        if (host.contains('sigma.upla.edu.pe')) {
          if (path.contains('MostrarInfoEstudiante')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'est_Id': 'U00001A',
                  'estudiante': 'ANA PEREZ',
                  'carrera': 'INGENIERIA',
                  'facultad': 'ING',
                  'sede': 'HU',
                  'nivel': '5',
                  'pes_Id': '2022',
                  'modalidad': 'PRESENCIAL',
                  'matriculado': true,
                  'creditoAprobado': 80,
                },
              }),
              200,
            );
          }
          if (path.contains('MostrarNotasResumen')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'promedio': 15.2,
                  'creditosAprobados': 80,
                  'creditosTotales': 200,
                  'numeroMatriculas': 5,
                },
              }),
              200,
            );
          }
          if (path.contains('ListarPromediosResumen')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {'anio': 2026, 'periodo': 1, 'promedio': 14.5},
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }
        if (host.contains('services.upla.edu.pe')) {
          return http.Response(
            jsonEncode({'rpta': 'Correcto', 'token': 'idiomas-tok'}),
            200,
          );
        }
        if (host.contains('apidiomas.upla.edu.pe')) {
          return http.Response(jsonEncode({'resultado': []}), 200);
        }
        return http.Response('{}', 200);
      });

      final sigmaClient = SigmaClient(transport: transport)..setToken('tok-A');
      final intranetClient = IntranetClient(
        transport: transport,
        scope: sigmaClient.scope,
      );
      store = AppStore(
        SigmaRepository(sigmaClient),
        intranet: IntranetRepository(intranetClient, clock: () => now),
        idiomas: IdiomasRepository(client: transport, scope: sigmaClient.scope),
        cache: _EmptyCache(),
        errorHandler: ErrorHandler(
          connectivity: _Online(),
          session: _NoSession(),
        ),
        connectivity: _Online(),
        scope: sigmaClient.scope,
      )..clock = () => now;
    });

    tearDown(() => store.dispose());

    Future<void> openHome({bool force = false}) async {
      await store.loadHomeEssentials(force: force);
      await _settle();
    }

    test('volver al inicio dentro del TTL no va a la red', () async {
      await openHome();
      expect(hits, isNotEmpty);
      hits.clear();
      now = now.add(const Duration(minutes: 2));
      await openHome();
      expect(hits, isEmpty);
    });

    test(
      'pasado el TTL de notas (5 min) solo vencen las notas y no periodos/perfil/idiomas',
      () async {
        await openHome();
        hits.clear();
        now = now.add(const Duration(minutes: 6));
        await openHome();
        expect(
          hits.any((h) => h.contains('consultarPeriodosMatriculados')),
          isFalse,
        );
        expect(hits.any((h) => h.contains('services.upla.edu.pe')), isFalse);
        expect(hits.any((h) => h.contains('ListarPromediosResumen')), isTrue);
      },
    );

    test('pull-to-refresh (force: true) recarga todo', () async {
      await openHome();
      hits.clear();
      now = now.add(const Duration(seconds: 35));
      await openHome(force: true);
      expect(
        hits.any((h) => h.contains('consultarPeriodosMatriculados')),
        isTrue,
      );
      expect(hits.any((h) => h.contains('services.upla.edu.pe')), isTrue);
    });

    test('loadIdiomasMatricula respeta su TTL de 1 hora', () async {
      await store.loadIdiomasMatricula();
      final firstCount = hits
          .where((h) => h.contains('services.upla.edu.pe'))
          .length;
      expect(firstCount, 1);

      await store.loadIdiomasMatricula();
      expect(
        hits.where((h) => h.contains('services.upla.edu.pe')),
        hasLength(1),
      );

      await store.loadIdiomasMatricula(force: true);
      expect(
        hits.where((h) => h.contains('services.upla.edu.pe')),
        hasLength(2),
      );
    });
  });

  group('diagnóstico de conectividad por rol y ciclo de vida', () {
    test(
      'docente solo sondea SIGMA; estudiante sondea Intranet, SIGMA e Idiomas',
      () async {
        var now = DateTime(2026, 11, 26, 10);
        final hosts = <String>[];
        final conn = ConnectivityService(
          connectivity: _Wifi(),
          httpClient: MockClient((req) async {
            hosts.add(req.url.host);
            return http.Response('ok', 200);
          }),
          clock: () => now,
        );
        addTearDown(conn.dispose);

        expect(ConnectivityService.pingInterval, const Duration(minutes: 3));
        await conn.start();
        expect(hosts.toSet(), {
          'sigma.upla.edu.pe',
          'intranet.upla.edu.pe',
          'services.upla.edu.pe',
          'apidiomas.upla.edu.pe',
        });

        // Modo docente: solo SIGMA.
        hosts.clear();
        conn.setTeacherMode(true);
        await _settle();
        expect(hosts, ['sigma.upla.edu.pe']);
        expect(conn.isFullyOnline, isTrue);

        // Varios errores de red seguidos: un solo ciclo por minPingGap.
        hosts.clear();
        now = now.add(const Duration(minutes: 1));
        conn.reportNetworkError();
        conn.reportNetworkError();
        await _settle();
        expect(hosts, ['sigma.upla.edu.pe']);

        // En segundo plano (Windows minimizada = hidden) no se sondea.
        hosts.clear();
        conn.handleLifecycle(AppLifecycleState.inactive);
        expect(conn.isForeground, isTrue);
        conn.handleLifecycle(AppLifecycleState.hidden);
        expect(conn.isForeground, isFalse);
        now = now.add(const Duration(minutes: 5));
        conn.reportNetworkError();
        await _settle();
        expect(hosts, isEmpty);

        // Al volver: un ciclo en el acto.
        conn.handleLifecycle(AppLifecycleState.resumed);
        await _settle();
        expect(hosts, ['sigma.upla.edu.pe']);
      },
    );
  });
}
