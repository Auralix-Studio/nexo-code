part of '../app_store.dart';

/// Módulo docente (100 % SIGMA): secciones, horario derivado, marcaciones,
/// cumplimiento, asistencia de alumnos, registro de notas y reporte auxiliar.
mixin _TeacherStore on _StoreBase {
  AsyncValue<TeacherInfo> teacherInfo = const AsyncValue.idle();
  AsyncValue<List<TeacherSubject>> teacherSubjects = const AsyncValue.idle();
  AsyncValue<List<ScheduleClass>> teacherSchedule = const AsyncValue.idle();
  AsyncValue<List<TeacherPunch>> teacherMarcacion = const AsyncValue.idle();
  AsyncValue<List<TeacherClassCompliance>> teacherCumplimiento =
      const AsyncValue.idle();
  AsyncValue<List<VirtualClass>> teacherVirtual = const AsyncValue.idle();

  final Map<String, Future<List<TeacherUnitCatalog>>> _teacherUnits = {};
  final Map<String, Future<List<TeacherUnitCatalog>>> _teacherAttUnits = {};
  final Map<int, Future<List<GradeType>>> _gradeTypes = {};
  final Map<String, AsyncValue<List<TeacherStudent>>> _teacherStudents = {};
  final Map<String, AsyncValue<AttendanceSheet>> _attendance = {};

  /// Cuándo llegó de la red el roster / la hoja de cada sección: el tablero
  /// no los vuelve a pedir antes de [FreshnessTtl.teacherRoster].
  final Map<String, DateTime> _rosterAt = {};
  final Map<String, DateTime> _attendanceAt = {};
  bool _resumenLoading = false;

  bool get tieneDocente => _teacher != null;

  TeacherRepository _teacherReady() {
    final d = _teacher;
    if (d == null) {
      throw StateError('Teacher module is not available.');
    }
    return d;
  }

  void _clearTeacher() {
    teacherInfo = const AsyncValue.idle();
    teacherSubjects = const AsyncValue.idle();
    teacherSchedule = const AsyncValue.idle();
    teacherMarcacion = const AsyncValue.idle();
    teacherCumplimiento = const AsyncValue.idle();
    teacherVirtual = const AsyncValue.idle();
    _teacherUnits.clear();
    _teacherAttUnits.clear();
    _gradeTypes.clear();
    _attendance.clear();
    _teacherStudents.clear();
    _rosterAt.clear();
    _attendanceAt.clear();
  }

  bool _sectionFresh(Map<String, DateTime> loadedAt, String section) {
    final at = loadedAt[section];
    return at != null && clock().difference(at) < FreshnessTtl.teacherRoster;
  }

  AsyncValue<List<TeacherStudent>> alumnosDe(String cleAuto) =>
      _teacherStudents[cleAuto] ?? const AsyncValue.idle();

  /// Hoja de asistencia de la sección (estado compartido por las pestañas).
  AsyncValue<AttendanceSheet> asistenciaDe(String courseId) =>
      _attendance[courseId] ?? const AsyncValue.idle();

  /// Hojas de asistencia ya cargadas, por sección.
  Map<String, AttendanceSheet> get docenteHojas => {
    for (final e in _attendance.entries)
      if (e.value.value != null) e.key: e.value.value!,
  };

  /// Rosters (con notas y % de asistencia) ya cargados, por sección.
  Map<String, List<TeacherStudent>> get docenteRosters => {
    for (final e in _teacherStudents.entries)
      if (e.value.value != null) e.key: e.value.value!,
  };

  Future<TeacherInfo?> loadTeacherInfo({bool force = false}) =>
      _wrap<TeacherInfo>(
        () async {
          final v = await _teacherReady().infoDocente();
          return v ?? const TeacherInfo(code: '', firstName: '', lastName: '');
        },
        () => teacherInfo,
        (v) => teacherInfo = v,
        cached: () => _cache.getDocenteInfo(),
        persist: (v) => _cache.saveDocenteInfo(v),
        operationName: 'loadTeacherInfo',
        ttl: FreshnessTtl.profile,
        force: force,
      );

  Future<List<TeacherSubject>?> loadTeacherSubjects({bool force = false}) =>
      _wrap(
        () => _teacherReady().asignaturas(),
        () => teacherSubjects,
        (v) => teacherSubjects = v,
        cached: () => _cache.getDocenteCursos(),
        persist: (v) => _cache.saveDocenteCursos(v),
        operationName: 'loadTeacherSubjects',
        ttl: FreshnessTtl.schedule,
        force: force,
      );

  /// El horario sale de las mismas secciones: se reutiliza su carga (y su
  /// single-flight) en vez de volver a pedir `GetAsignaturaDocente`.
  Future<List<ScheduleClass>?> loadDocenteHorario({bool force = false}) =>
      _wrap(
        () async {
          _teacherReady();
          final subjects = await loadTeacherSubjects(force: force);
          if (subjects == null) {
            throw teacherSubjects.error ??
                const NetworkException('Sin asignaturas del docente.');
          }
          return TeacherRepository.scheduleFromSubjects(subjects);
        },
        () => teacherSchedule,
        (v) => teacherSchedule = v,
        cached: () => _cache.getDocenteHorario(),
        persist: (v) => _cache.saveDocenteHorario(v),
        operationName: 'loadDocenteHorario',
        ttl: FreshnessTtl.schedule,
        force: force,
      );

  /// Marcaciones de los últimos 30 días.
  Future<List<TeacherPunch>?> loadTeacherMarcacion({bool force = false}) =>
      _wrap(
        () {
          final now = clock();
          return _teacherReady().historialMarcacion(
            inicio: now.subtract(const Duration(days: 30)),
            fin: now,
          );
        },
        () => teacherMarcacion,
        (v) => teacherMarcacion = v,
        operationName: 'loadTeacherMarcacion',
        ttl: FreshnessTtl.teacherRoster,
        force: force,
      );

  /// Clases programadas de las últimas dos semanas con su estado de marcación
  /// (entrada/salida). Pagina hasta agotar resultados (máx. 4 páginas).
  Future<List<TeacherClassCompliance>?> loadTeacherCumplimiento({
    bool force = false,
  }) => _wrap(
    () async {
      final repo = _teacherReady();
      final now = clock();
      final inicio = now.subtract(const Duration(days: 14));
      final all = <TeacherClassCompliance>[];
      final seen = <String>{};
      for (var page = 1; page <= 4; page++) {
        final chunk = await repo.cumplimiento(
          inicio: inicio,
          fin: now,
          pagina: page,
        );
        var added = 0;
        for (final c in chunk) {
          final key = '${c.date}|${c.startTime}|${c.subject}|${c.section}';
          if (seen.add(key)) {
            all.add(c);
            added++;
          }
        }
        // Página vacía o repetida: no hay más resultados.
        if (added == 0) break;
      }
      return all;
    },
    () => teacherCumplimiento,
    (v) => teacherCumplimiento = v,
    operationName: 'loadTeacherCumplimiento',
    ttl: FreshnessTtl.teacherRoster,
    force: force,
  );

  /// Clases del día para marcación virtual.
  Future<List<VirtualClass>?> loadTeacherVirtual({bool force = false}) => _wrap(
    () => _teacherReady().clasesVirtuales(),
    () => teacherVirtual,
    (v) => teacherVirtual = v,
    operationName: 'loadTeacherVirtual',
    force: force,
  );

  /// Marca entrada/salida virtual y recarga las clases del día.
  Future<SaveResult> marcarVirtual(String codigo) async {
    final res = await _save((r) => r.marcarVirtual(codigo));
    await loadTeacherVirtual(force: true);
    return res;
  }

  /// Memoiza un catálogo por clave durante la sesión; si la carga falla se
  /// descarta para reintentar en la próxima llamada.
  Future<T> _memo<K, T>(
    Map<K, Future<T>> cache,
    K key,
    Future<T> Function(TeacherRepository repo) load,
  ) {
    final hit = cache[key];
    if (hit != null) return hit;
    final fut = _scope.run(() async {
      final r = await load(_teacherReady());
      _scope.check();
      return r;
    });
    cache[key] = fut;
    fut.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(cache[key], fut)) cache.remove(key);
      },
    );
    return fut;
  }

  /// Unidades de la sección para registrar notas.
  Future<List<TeacherUnitCatalog>> docenteUnidades(TeacherSubject course) =>
      _memo(_teacherUnits, course.id, (r) => r.unidadesNotas(course));

  /// Unidades de la sección para registrar asistencia.
  Future<List<TeacherUnitCatalog>> docenteUnidadesAsistencia(
    TeacherSubject course,
  ) => _memo(_teacherAttUnits, course.id, (r) => r.unidadesAsistencia(course));

  /// Tipos de nota (EV/DE/PR…) de una unidad.
  Future<List<GradeType>> docenteTiposNota(int unidadId) =>
      _memo(_gradeTypes, unidadId, (r) => r.tiposNota(unidadId));

  /// Carga (o recarga) la hoja de asistencia completa de la sección.
  Future<void> loadDocenteAsistencia(TeacherSubject course) =>
      _singleFlight<void>(
        'teacherAtt:${course.id}',
        () => _scope.run(() async {
          _attendance[course.id] = AsyncValue.loading(
            _attendance[course.id]?.value,
          );
          _notify();
          try {
            final r = await _teacherReady().asistencia(course);
            if (!_scope.isCurrent) return;
            _attendance[course.id] = AsyncValue.data(r);
            _attendanceAt[course.id] = clock();
          } catch (e) {
            if (!_scope.isCurrent) return;
            _attendance[course.id] = AsyncValue.failure(
              e,
              _attendance[course.id]?.value,
            );
          }
          _notify();
        }),
      );

  /// Hora oficial de SIGMA (para la hora de la sesión de asistencia).
  Future<DateTime> docenteHoraServidor() =>
      _scope.run(() => _teacherReady().horaServidor());

  Future<SaveResult> _save(
    Future<String?> Function(TeacherRepository) op,
  ) => _scope.run(() async {
    try {
      final msg = await op(_teacherReady());
      if (!_scope.isCurrent) {
        return (error: const StaleSessionException().toString(), message: null);
      }
      return (error: null, message: msg);
    } catch (e) {
      if (!_scope.isCurrent) {
        return (error: const StaleSessionException().toString(), message: null);
      }
      return (error: humanizeError(e), message: null);
    }
  });

  /// Registra la asistencia de una sesión (todos los alumnos).
  Future<SaveResult> registrarAsistencia(
    TeacherSubject course, {
    required DateTime fecha,
    required int unidadId,
    required List<({AttendanceStudent student, int state})> marks,
  }) async {
    final res = await _save(
      (r) =>
          r.registrarAsistencia(fecha: fecha, unidadId: unidadId, marks: marks),
    );
    await loadDocenteAsistencia(course);
    return res;
  }

  /// Corrige marcas de asistencia ya registradas.
  Future<SaveResult> actualizarAsistencia(
    TeacherSubject course,
    List<({AttendanceMark mark, AttendanceStudent student, int state})> changes,
  ) async {
    final res = await _save((r) => r.actualizarAsistencia(changes));
    await loadDocenteAsistencia(course);
    return res;
  }

  /// Guarda notas: las nuevas van a `InsertarNotas` y las existentes a
  /// `UpdateNota`, cada grupo en una sola petición. Luego recarga el roster.
  Future<SaveResult> guardarNotas(
    TeacherSubject course,
    List<GradeWrite> rows,
  ) async {
    final inserts = rows.where((r) => !r.isUpdate).toList();
    final updates = rows.where((r) => r.isUpdate).toList();
    final res = await _save((r) async {
      String? msg;
      if (inserts.isNotEmpty) msg = await r.insertarNotas(inserts);
      if (updates.isNotEmpty) msg = await r.actualizarNotas(updates);
      return msg;
    });
    // Aunque una parte falle, la otra pudo guardarse: siempre recargar.
    await loadDocenteAlumnos(course.id, tipoCalif: course.tipoCalif);
    return res;
  }

  /// Registro auxiliar de la sección en `pdf` o `xlsx`.
  Future<({Uint8List bytes, String filename})> docenteReporteAuxiliar(
    TeacherSubject course, {
    required String tipo,
  }) => _scope.run(() async {
    final r = await _teacherReady().reporteAuxiliar(course, tipo: tipo);
    _scope.check();
    return r;
  });

  /// Roster de la sección con notas y % de asistencia.
  Future<void> loadDocenteAlumnos(String cleAuto, {int tipoCalif = 0}) =>
      _singleFlight<void>(
        'teacherRoster:$cleAuto',
        () => _scope.run(() async {
          _teacherStudents[cleAuto] = AsyncValue.loading(
            _teacherStudents[cleAuto]?.value,
          );
          _notify();
          try {
            var fromNetwork = false;
            final v = await _errorHandler.withFallback<List<TeacherStudent>>(
              remote: () async {
                final roster = await _teacherReady().estudiantesSeccion(
                  cleAuto: cleAuto,
                  tipoCalif: tipoCalif,
                );
                fromNetwork = true;
                return roster;
              },
              cached: () async {
                final c = await _cache.getDocenteAlumnos(cleAuto);
                return (c == null || c.isEmpty) ? null : c;
              },
              operationName: 'loadDocenteAlumnos($cleAuto)',
            );
            if (!_scope.isCurrent) return;
            _teacherStudents[cleAuto] = AsyncValue.data(v);
            if (fromNetwork) _rosterAt[cleAuto] = clock();
            if (v.isNotEmpty) await _cache.saveDocenteAlumnos(cleAuto, v);
          } catch (e) {
            if (!_scope.isCurrent) return;
            _teacherStudents[cleAuto] = AsyncValue.failure(
              e,
              _teacherStudents[cleAuto]?.value,
            );
          }
          _notify();
        }),
      );

  /// Hay secciones del resumen docente cargándose.
  bool get docenteResumenLoading => _resumenLoading;

  /// Roster y hoja de asistencia de todas las secciones, para el tablero
  /// (agenda, clases sin asistencia y alumnos en riesgo). De a dos secciones a
  /// la vez para no saturar SIGMA. Respeta [FreshnessTtl.teacherRoster] salvo
  /// con [force] (pull-to-refresh).
  Future<void> loadDocenteResumen({bool force = false}) async {
    if (_resumenLoading) return;
    final courses =
        teacherSubjects.value ?? await loadTeacherSubjects(force: force);
    if (courses == null || courses.isEmpty) return;
    _resumenLoading = true;
    _notify();
    try {
      final queue = [...courses];
      Future<void> worker() async {
        while (queue.isNotEmpty) {
          if (!_scope.isCurrent) return;
          final c = queue.removeAt(0);
          await Future.wait([
            if (force ||
                !alumnosDe(c.id).hasValue ||
                !_sectionFresh(_rosterAt, c.id))
              loadDocenteAlumnos(c.id, tipoCalif: c.tipoCalif),
            if (force ||
                !asistenciaDe(c.id).hasValue ||
                !_sectionFresh(_attendanceAt, c.id))
              loadDocenteAsistencia(c),
          ]);
        }
      }

      await Future.wait([worker(), worker()]);
    } finally {
      _resumenLoading = false;
      _notify();
    }
  }
}
