import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:nexo/core/error_handler.dart';
import 'package:nexo/core/errors.dart';
import 'package:nexo/core/session_scope.dart';
import 'package:nexo/core/storage.dart';
import 'package:nexo/data/local/cache_manager.dart';
import 'package:nexo/data/repositories/idiomas_repository.dart';
import 'package:nexo/data/repositories/intranet_repository.dart';
import 'package:nexo/data/repositories/sigma_repository.dart';
import 'package:nexo/data/repositories/teacher_repository.dart';
import 'package:nexo/data/resolver.dart';
import 'package:nexo/data/services/connectivity_service.dart';
import 'package:nexo/data/store/async_value.dart';
import 'package:nexo/domain/course_status.dart';
import 'package:nexo/domain/dashboard_widget_config.dart';
import 'package:nexo/domain/data_freshness.dart';
import 'package:nexo/domain/grade_calculator.dart';
import 'package:nexo/domain/grade_paste.dart';
import 'package:nexo/domain/idiomas_models.dart';
import 'package:nexo/domain/models.dart';
import 'package:nexo/domain/passing_rule.dart';
import 'package:nexo/domain/unified_models.dart';

export 'package:nexo/data/store/async_value.dart';

part 'store/store_base.dart';
part 'store/dashboard_store.dart';
part 'store/student_store.dart';
part 'store/payments_store.dart';
part 'store/teacher_store.dart';
part 'store/teacher_drafts_store.dart';

/// Estado central de la app (arquitectura 100 % directa, sin backend):
/// - Estudiantes → Intranet UPLA ([IntranetRepository]) + Centro de Idiomas
///   ([IdiomasRepository]) + servicios complementarios/respaldo en SIGMA
///   ([SigmaRepository]).
/// - Docentes → SIGMA ([TeacherRepository]).
///
/// Cada área vive en su propio archivo de `store/`: infraestructura común
/// ([_StoreBase]), tablero, estudiante, pagos, docente y borradores del
/// docente. Aquí queda la coordinación: hidratación, arranque, reintentos,
/// cambio de contraseña y cierre de sesión.
class AppStore extends _StoreBase
    with
        _DashboardStore,
        _StudentStore,
        _PaymentsStore,
        _TeacherStore,
        _TeacherDraftsStore {
  AppStore(
    super.sigma, {
    required super.cache,
    required super.errorHandler,
    required super.connectivity,
    super.intranet,
    super.teacher,
    super.idiomas,
    super.scope,
  }) {
    // El layout del dashboard debe cargarse SIEMPRE (no solo al hidratar):
    // tras un login fresco `hydrateFromCache` no corre y el Home quedaba con
    // spans por defecto rotos (tarjetas aplastadas en móvil).
    _loadDashboardLayout();
  }

  Future<void> hydrateFromCache() => _scope.run(() async {
    _loadDashboardLayout();
    await Future.wait([
      _hydrate(
        'loadProfile',
        _cache.getStudent,
        () => profile,
        (v) => profile = v,
      ),
      _hydrate(
        'loadPeriodos',
        _cache.getPeriodos,
        () => periodos,
        (v) => periodos = v,
      ),
      _hydrate(
        'loadHorarioActual',
        _cache.getHorario,
        () => _baseSchedule,
        (v) => _baseSchedule = v,
      ),
      _hydrate(
        'loadPromedios',
        _cache.getPromedios,
        () => promedios,
        (v) => promedios = v,
      ),
      _hydrate(
        'loadCuotasPendientes',
        _cache.getPagos,
        () => pendingInstallments,
        (v) => pendingInstallments = v,
      ),
    ]);
    if (_scope.isCurrent) PassingRule.resolveFrom(periodos.value);
  });

  /// Datos del inicio del estudiante. Cada carga respeta su [FreshnessTtl]:
  /// lo descargado recientemente no se vuelve a pedir; [force]
  /// (pull-to-refresh) recarga todo y limpia el memo en memoria de la Intranet.
  Future<void> loadHomeEssentials({bool force = false}) => _singleFlight<void>(
    'home',
    () => _scope.run(() async {
      if (force) _intranet?.clearCache();
      // Los periodos van primero: `periodoActivo` alimenta al perfil, horario y
      // boleta. Cargarlos en paralelo provocaba consultar un periodo adivinado
      // por fecha.
      await loadPeriodos(force: force);
      if (!_scope.isCurrent) return;
      // La boleta no bloquea el refresco del inicio ni espera a pagos/idiomas.
      unawaited(checkActiveBoleta(force: force));

      Future<void> loadAcademicSummary() async {
        await loadProfile(force: force);
        if (!_scope.isCurrent) return;
        final p = profile.value;
        if (p != null && p.studyPlan.isNotEmpty && p.level.isNotEmpty) {
          await loadResumen(p.studyPlan, p.level, force: force);
        }
      }

      await Future.wait([
        loadAcademicSummary(),
        loadHorarioActual(force: force),
        loadCuotasPendientes(force: force),
        loadPromedios(force: force),
        loadIdiomasMatricula(force: force),
      ]);
    }),
  );

  /// Reintenta lo que falló, lo que nunca llegó a cargar, o lo que resolvió
  /// desde caché porque el primer chequeo de conectividad aún no había
  /// terminado (falso negativo de offline al arranque).
  Future<void> retryFailedEssentials() => _scope.run(() async {
    bool needs(AsyncValue s, [String? opName]) {
      if (s.loading) return false;
      if (!s.hasValue) return true;
      if (opName != null && _startupCacheOps.contains(opName)) return true;
      return false;
    }

    if (needs(periodos, 'loadPeriodos')) await loadPeriodos(force: true);
    if (!_scope.isCurrent) return;
    final tasks = <Future<void>>[
      if (needs(profile, 'loadProfile')) loadProfile(force: true),
      if (needs(_baseSchedule, 'loadHorarioActual'))
        loadHorarioActual(force: true),
      if (needs(pendingInstallments, 'loadCuotasPendientes'))
        loadCuotasPendientes(force: true),
      if (needs(promedios, 'loadPromedios')) loadPromedios(force: true),
      if (needs(idiomasMatricula)) loadIdiomasMatricula(force: true),
    ];
    _startupCacheOps.clear();
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
    if (!_scope.isCurrent) return;
    final p = profile.value;
    if (needs(resumen) &&
        p != null &&
        p.studyPlan.isNotEmpty &&
        p.level.isNotEmpty) {
      await loadResumen(p.studyPlan, p.level, force: true);
    }
    if (!_scope.isCurrent) return;
    unawaited(checkActiveBoleta());
  });

  /// Cambia la contraseña directamente en SIGMA, actualiza las credenciales
  /// locales y cierra las sesiones secundarias (Intranet e Idiomas) para que
  /// reingresen con la nueva clave.
  Future<void> changePassword(String actual, String nueva) =>
      _scope.run(() async {
        await _sigma.changePassword(actual, nueva);
        _scope.check();
        final user = AppStorage.instance.credUser;
        if (user != null) await AppStorage.instance.setCredentials(user, nueva);
        _scope.check();
        _intranet?.invalidate();
        _idiomas?.invalidate();
        await AppStorage.instance.setIntranetSession(null, null);
      });

  Future<void> clear({bool invalidateSession = true}) {
    if (invalidateSession) _scope.invalidate();
    _resetBase();
    final cleared = _cache.clearAll();
    _clearStudent();
    _clearPayments();
    _clearTeacher();
    editingDashboardWidgetId = null;
    _intranet?.invalidate();
    _idiomas?.invalidate();
    _notify();
    return cleared;
  }
}
