import 'package:http/http.dart' as http;
import 'package:nexo/core/session_scope.dart';
import 'package:nexo/data/remote/idiomas_client.dart';
import 'package:nexo/domain/idiomas_models.dart';

export 'package:nexo/data/remote/idiomas_client.dart' show IdiomasLoginResult;

/// Repositorio del Centro de Idiomas UPLA (exclusivo para estudiantes).
/// Obtiene matrícula y notas directamente desde `services.upla.edu.pe` y
/// `apidiomas.upla.edu.pe`, con re-autenticación single-flight ante 401.
class IdiomasRepository {
  IdiomasRepository({
    required http.Client client,
    SessionScope? scope,
    IdiomasClient? idiomasClient,
  }) : _client =
           idiomasClient ?? IdiomasClient(transport: client, scope: scope);

  final IdiomasClient _client;

  void invalidate() => _client.invalidate();

  /// Inicia sesión en el portal de Idiomas y deja armada la renovación
  /// automática si el token vence durante la sesión.
  Future<IdiomasLoginResult> login(String username, String password) {
    _client.reauthenticate = () => _client.login(username, password);
    return _client.login(username, password);
  }

  /// Obtiene los cursos matriculados del estudiante en el Centro de Idiomas.
  Future<List<IdiomasCourse>> getMatricula(String username) async {
    final rows = await _client.getResultList(
      'Matricula/ListarMisAsignaturasMatriculadas/$username',
    );
    return rows
        .whereType<Map>()
        .map((e) => IdiomasCourse.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// Obtiene las notas de un curso específico por su ID de detalle de matrícula.
  Future<List<dynamic>> getNotas(int detMatriculaId) =>
      _client.getResultList('Nota/NotasInglesXDetMatriculaId/$detMatriculaId');

  /// Obtiene las notas de todos los cursos con concurrencia acotada (máx. 3)
  /// para cargar rápido sin saturar `apidiomas.upla.edu.pe`.
  Future<List<dynamic>> getNotasForCourses(
    List<IdiomasCourse> courses, {
    int concurrency = 3,
  }) async {
    if (courses.isEmpty) return const [];
    final results = List<List<dynamic>>.filled(courses.length, const []);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final i = nextIndex++;
        if (i >= courses.length) return;
        results[i] = await getNotas(courses[i].detMatriculaId);
      }
    }

    final workerCount = courses.length < concurrency
        ? courses.length
        : concurrency;
    await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
    return results.expand((n) => n).toList();
  }
}
