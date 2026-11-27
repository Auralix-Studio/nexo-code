part of '../app_store.dart';

/// Datos académicos del estudiante:
/// - **Intranet UPLA** (primaria): periodos matriculados, perfil/constancia,
///   horario, boletas (competencias y legacy), detalle de cursos y récord.
/// - **Centro de Idiomas** (estudiantes): matrícula vigente y notas de inglés,
///   combinadas al vuelo en [schedule].
/// - **SIGMA** (complemento/respaldo): enriquecimiento de perfil, resumen de
///   créditos/promedios, publicaciones y Wi-Fi institucional.
mixin _StudentStore on _StoreBase {
  static const _ckResumen = 'resumen';

  AsyncValue<Student> profile = const AsyncValue.idle();
  AsyncValue<List<Term>> periodos = const AsyncValue.idle();
  AsyncValue<List<IdiomasCourse>> idiomasMatricula = const AsyncValue.idle();
  AsyncValue<List<dynamic>> idiomasNotas = const AsyncValue.idle();
  AsyncValue<List<ScheduleClass>> _baseSchedule = const AsyncValue.idle();
  AsyncValue<GradesSummary> resumen = const AsyncValue.idle();
  AsyncValue<List<TermAverage>> promedios = const AsyncValue.idle();
  AsyncValue<List<RecordCourse>> record = const AsyncValue.idle();
  AsyncValue<EnrollmentCertificate> certificate = const AsyncValue.idle();
  AsyncValue<List<Publication>> publications = const AsyncValue.idle();
  AsyncValue<WifiCredential> wifi = const AsyncValue.idle();
  AsyncValue<GradesCount> gradesCount = const AsyncValue.idle();

  final Map<String, AsyncValue<List<ReportCardCourse>>> _boleta = {};
  final Map<String, AsyncValue<CourseGradeDetail>> _detalle = {};
  final Map<String, AsyncValue<List<CourseGrade>>> _boletaLegacy = {};
  final Map<String, AsyncValue<List<CourseGrade>>> _notasByPeriodo = {};
  DateTime? _idiomasLoadedAt;

  void Function(String course, String grade)? onGradeChange;

  void _clearStudent() {
    profile = const AsyncValue.idle();
    periodos = const AsyncValue.idle();
    PassingRule.current = PassingRule.standard;
    _baseSchedule = const AsyncValue.idle();
    _idiomasLoadedAt = null;
    resumen = const AsyncValue.idle();
    promedios = const AsyncValue.idle();
    record = const AsyncValue.idle();
    _boleta.clear();
    _boletaLegacy.clear();
    _detalle.clear();
    _notasByPeriodo.clear();
    certificate = const AsyncValue.idle();
    idiomasMatricula = const AsyncValue.idle();
    idiomasNotas = const AsyncValue.idle();
    publications = const AsyncValue.idle();
    wifi = const AsyncValue.idle();
    gradesCount = const AsyncValue.idle();
  }

  /// Avisa localmente cuando una nota cambia respecto a la última boleta
  /// guardada en el dispositivo.
  void _checkGrades(Iterable<(String, String)> items) {
    final entries = items.where((e) => e.$2.isNotEmpty && e.$2 != '—');
    if (entries.isEmpty) return;
    final s = AppStorage.instance;
    Map<String, dynamic> prev = {};
    final raw = s.gradeSnapshot;
    final firstTime = raw == null;
    if (raw != null) {
      try {
        prev = jsonDecode(raw) as Map<String, dynamic>;
      } catch (_) {}
    }
    final next = Map<String, dynamic>.from(prev);
    for (final (course, grade) in entries) {
      final before = prev[course] as String?;
      next[course] = grade;
      if (!firstTime && before != grade && onGradeChange != null) {
        onGradeChange!(course, grade);
      }
    }
    s.setGradeSnapshot(jsonEncode(next));
  }

  // ── Resolvers directos (Intranet primaria + SIGMA respaldo/enriquecimiento)

  late final Resolver<Student> _studentRes = Resolver(
    sources: [
      ..._intra((r) async {
        final p = periodoActivo;
        final now = clock();
        final s = await r.infoEstudiante(
          year: p?.year ?? now.year,
          periodo: p?.number ?? (now.month <= 7 ? 1 : 2),
        );
        if (s == null) throw const NetworkException('Intranet sin perfil.');
        return s;
      }),
      _sigmaSource('sigma', _sigma.infoEstudiante),
    ],
    merge: MergeStrategies.fold<Student>((a, b) => a.mergeWith(b)),
    isEmpty: (s) => s.id.isEmpty && s.fullName.isEmpty,
  );

  late final Resolver<List<Term>> _periodosRes = Resolver(
    sources: [
      ..._intra((r) => r.periodosMatriculados()),
      _sigmaSource('sigma', _sigma.periodosEstudiante),
    ],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  late final Resolver<List<ScheduleClass>> _horarioRes = Resolver(
    sources: [
      ..._intra((r) {
        final p = periodoActivo;
        final now = clock();
        return r.horarioMatriculados(
          p?.year ?? now.year,
          p?.number ?? (now.month <= 7 ? 1 : 2),
        );
      }),
      _sigmaSource('sigma', () => _sigma.schedule()),
    ],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  // ── Horario (Intranet + Centro de Idiomas vigente) ──────────────────────

  List<IdiomasCourse> get idiomasVigentes {
    final list = idiomasMatricula.value;
    if (list == null || list.isEmpty) return [];
    final now = clock();
    return list.where((c) => c.anio == now.year && c.mes == now.month).toList();
  }

  /// Combina al vuelo el horario base universitario con las clases vigentes
  /// del Centro de Idiomas, evitando duplicar bloques de tipo `'I'`.
  AsyncValue<List<ScheduleClass>> get schedule {
    final base = _baseSchedule;
    final idiomas = idiomasVigentes;
    if (idiomas.isEmpty) return base;

    final idiomasClasses = idiomas
        .expand((c) => c.toScheduleClasses())
        .toList();
    if (!base.hasValue) {
      if (base.loading) return const AsyncValue.loading();
      return AsyncValue.data(idiomasClasses);
    }

    final current = base.value ?? const [];
    final filtered = current.where((s) => s.typeCode != 'I').toList();
    return AsyncValue.data([...filtered, ...idiomasClasses]);
  }

  @visibleForTesting
  void setBaseScheduleForTesting(AsyncValue<List<ScheduleClass>> value) {
    _baseSchedule = value;
  }

  // ── Periodo activo, promedios y créditos ────────────────────────────────

  Term? get periodoActivo {
    final list = periodos.value;
    if (list == null) return null;
    for (final p in list) {
      if (p.isActive) return p;
    }
    return null;
  }

  /// Asignaturas del periodo activo que ya cerraron (talleres de medio ciclo).
  /// Se usa para no recordar clases de un curso que ya terminó.
  Set<String> get finishedSubjectsThisTerm {
    final p = periodoActivo;
    if (p == null) return const {};
    return finishedSubjects(boletaOf(p.year, p.number).value);
  }

  /// Promedio ponderado histórico real: prioriza el récord curricular de la
  /// Intranet (ponderado por créditos), luego el resumen oficial de SIGMA,
  /// luego el perfil y por último el promedio de ciclos.
  double? get promedioAcumulado {
    final historial = record.value;
    if (historial != null && historial.isNotEmpty) {
      double sumaPonderada = 0;
      double sumaCreditos = 0;
      for (final c in historial) {
        final g = c.grade;
        if (g == null || c.creditos <= 0) continue;
        sumaPonderada += g * c.creditos;
        sumaCreditos += c.creditos;
      }
      if (sumaCreditos > 0) return sumaPonderada / sumaCreditos;
    }

    final oficial = resumen.value?.average;
    if (oficial != null && oficial > 0) return oficial;

    final fromProfile = profile.value?.gpa;
    if (fromProfile != null && fromProfile > 0) return fromProfile;

    final list = promedios.value;
    if (list == null) return null;
    final activo = periodoActivo;
    return GradeCalculator.promedioAcumulado(
      list,
      activeYear: activo?.year,
      activeNumber: activo?.number,
    );
  }

  /// La boleta del ciclo activo aún está cargando por primera vez (el
  /// promedio del ciclo sale de ella).
  bool get promedioCicloLoading {
    final activo = periodoActivo;
    if (activo == null) return periodos.showSkeleton;
    return isNewModel(activo.year, activo.number)
        ? boletaOf(activo.year, activo.number).showSkeleton
        : boletaLegacyOf(activo.year, activo.number).showSkeleton;
  }

  double? get promedioCicloActual {
    final activo = periodoActivo;
    if (activo == null) return null;
    if (isNewModel(activo.year, activo.number)) {
      final courses = boletaOf(activo.year, activo.number).value;
      if (courses == null) return null;
      return GradeCalculator.promedioPonderadoBoleta(
        courses,
        gradeOf: realAverageOf,
      );
    }
    final courses = boletaLegacyOf(activo.year, activo.number).value;
    if (courses == null) return null;
    return GradeCalculator.promedioPonderadoLegacy(
      courses,
      activeYear: activo.year,
      activeNumber: activo.number,
    );
  }

  /// Nota a mostrar (y a promediar) para un curso de la boleta, siempre en
  /// escala vigesimal. En proceso: promedio real desde las unidades si ya está
  /// cargado y dentro de rango; cerrado o taller (0–100): la nota vigesimal.
  double? realAverageOf(ReportCardCourse c) {
    if (c.inProgress) {
      final computed = _detalle[c.enrollmentSubjectId]?.value?.computedAverage;
      if (computed != null && computed >= 0 && computed <= 20.5) {
        return computed;
      }
    }
    return c.vigesimalAverage;
  }

  /// Créditos aprobados: usa perfil/resumen y, si ambos reportan 0 (visto en
  /// cuentas reales), cae a los cursos aprobados del récord curricular.
  int? get approvedCredits {
    final p = profile.value?.creditsApproved;
    final r = resumen.value?.approvedCredits;
    if (p != null && p > 0) return p;
    if (r != null && r > 0) return r;
    final historial = record.value;
    if (historial != null && historial.isNotEmpty) {
      final sum = historial
          .where((c) => PassingRule.current.passes(c.grade) && c.creditos > 0)
          .fold<int>(0, (acc, c) => acc + c.creditos.round());
      if (sum > 0) return sum;
    }
    return p ?? r;
  }

  int? get totalCredits => resumen.value?.totalCredits;

  // ── Cargas ──────────────────────────────────────────────────────────────

  Future<Student?> loadProfile({bool force = false}) => _wrap(
    () => _studentRes.load(),
    () => profile,
    (v) => profile = v,
    cached: _cache.getStudent,
    persist: _cache.saveStudent,
    operationName: 'loadProfile',
    ttl: FreshnessTtl.profile,
    force: force,
  );

  Future<List<Term>?> loadPeriodos({bool force = false}) =>
      _scope.run(() async {
        final result = await _wrap(
          () => _resolveOrEmpty(_periodosRes),
          () => periodos,
          (v) => periodos = v,
          cached: () => _cache.getPeriodos(),
          persist: (v) => _cache.savePeriodos(v),
          operationName: 'loadPeriodos',
          ttl: FreshnessTtl.terms,
          force: force,
        );
        if (!_scope.isCurrent) return null;
        // El periodo más antiguo es la cohorte de ingreso, de donde sale la
        // regla de nota mínima aprobatoria.
        PassingRule.resolveFrom(periodos.value);
        return result;
      });

  Future<List<ScheduleClass>?> loadHorarioActual({bool force = false}) => _wrap(
    () => _resolveOrEmpty(_horarioRes),
    () => _baseSchedule,
    (v) => _baseSchedule = v,
    cached: () => _cache.getHorario(),
    persist: (v) => _cache.saveHorario(v),
    operationName: 'loadHorarioActual',
    ttl: FreshnessTtl.schedule,
    force: force,
  );

  /// Carga la matrícula y notas del Centro de Idiomas (solo estudiantes).
  /// Respeta [FreshnessTtl.languages] (1 h) salvo con `force: true`.
  Future<void> loadIdiomasMatricula({bool force = false}) =>
      _singleFlight<void>(
        'loadIdiomasMatricula',
        () => _scope.run(() async {
          final r = _idiomas;
          if (r == null) return;
          final s = AppStorage.instance;
          final user = s.credUser;
          final pass = s.credPass;
          if (user == null || pass == null) return;
          final at = _idiomasLoadedAt;
          if (!force &&
              idiomasMatricula.hasValue &&
              idiomasMatricula.error == null &&
              at != null &&
              clock().difference(at) < FreshnessTtl.languages) {
            return;
          }
          try {
            idiomasMatricula = AsyncValue.loading(idiomasMatricula.value);
            _notify();
            final loginResult = await r.login(user, pass);
            if (!_scope.isCurrent) return;
            if (loginResult == IdiomasLoginResult.invalidCredentials) {
              // El estudiante no tiene cuenta de Idiomas o su clave difiere.
              idiomasMatricula = const AsyncValue.data([]);
              idiomasNotas = const AsyncValue.data([]);
              _idiomasLoadedAt = clock();
              _notify();
              return;
            }
            if (loginResult == IdiomasLoginResult.networkError) {
              throw const NetworkException(
                'No se pudo conectar al Centro de Idiomas.',
              );
            }
            final courses = await r.getMatricula(user);
            if (!_scope.isCurrent) return;
            idiomasMatricula = AsyncValue.data(courses);

            if (courses.isNotEmpty) {
              final allNotas = await r.getNotasForCourses(courses);
              if (!_scope.isCurrent) return;
              idiomasNotas = AsyncValue.data(allNotas);
            } else {
              idiomasNotas = const AsyncValue.data([]);
            }
            _idiomasLoadedAt = clock();
            _notify();
          } catch (e) {
            if (!_scope.isCurrent) return;
            idiomasMatricula = AsyncValue.failure(e, idiomasMatricula.value);
            idiomasNotas = AsyncValue.failure(e, idiomasNotas.value);
            _notify();
          }
        }),
      );

  Future<GradesSummary?> loadResumen(
    String pesId,
    String level, {
    bool force = false,
  }) => _scope.run(() async {
    final result = await _wrap(
      () => _sigma
          .notasResumen(pesId, level)
          .then(
            (v) =>
                v ??
                const GradesSummary(
                  average: 0,
                  approvedCredits: 0,
                  totalCredits: 0,
                  enrollmentCount: 0,
                ),
          ),
      () => resumen,
      (v) => resumen = v,
      cached: () async {
        final raw = AppStorage.instance.getCache(_ckResumen);
        if (raw is Map) {
          return GradesSummary.fromJson(raw.cast<String, dynamic>());
        }
        return null;
      },
      persist: (v) => _setStorageCache(_ckResumen, v.toJson()),
      operationName: 'loadResumen:$pesId:$level',
      ttl: FreshnessTtl.grades,
      force: force,
    );
    if (!_scope.isCurrent) return null;
    // Si SIGMA reportó 0 créditos aprobados o 0 promedio, pedimos el récord
    // curricular en segundo plano para calcular los totales reales desde la
    // Intranet.
    if (result != null &&
        (result.approvedCredits == 0 || result.average == 0) &&
        !record.hasValue) {
      unawaited(loadRecord());
    }
    return result;
  });

  Future<List<TermAverage>?> loadPromedios({bool force = false}) => _wrap(
    _sigma.promediosResumen,
    () => promedios,
    (v) => promedios = v,
    cached: () => _cache.getPromedios(),
    persist: (v) => _cache.savePromedios(v),
    operationName: 'loadPromedios',
    ttl: FreshnessTtl.grades,
    force: force,
  );

  Future<void> checkActiveBoleta({bool force = false}) => _scope.run(() async {
    final activo = periodoActivo;
    if (activo == null) return;
    if (isNewModel(activo.year, activo.number)) {
      await loadBoleta(activo.year, activo.number, force: force);
    } else {
      await loadBoletaLegacy(activo.year, activo.number, force: force);
    }
  });

  AsyncValue<List<ReportCardCourse>> boletaOf(int year, int periodo) =>
      _boleta['$year-$periodo'] ?? const AsyncValue.idle();
  AsyncValue<List<CourseGrade>> boletaLegacyOf(int year, int periodo) =>
      _boletaLegacy['$year-$periodo'] ?? const AsyncValue.idle();
  AsyncValue<CourseGradeDetail> detalleOf(String id) =>
      _detalle[id] ?? const AsyncValue.idle();
  AsyncValue<List<CourseGrade>> notasOf(int year, int periodo) =>
      _notasByPeriodo['$year-$periodo'] ?? const AsyncValue.idle();

  Future<void> loadBoletaLegacy(
    int year,
    int periodo, {
    bool force = false,
  }) async {
    final key = '$year-$periodo';
    await _wrap<List<CourseGrade>>(
      () => _resolveOrEmpty(
        Resolver<List<CourseGrade>>(
          sources: [
            ..._intra((r) => r.boletaLegacy(year, periodo)),
            _sigmaSource('sigma', () => _sigma.notasPeriodo(year, periodo)),
          ],
          merge: MergeStrategies.firstWins,
          stopAfterFirst: true,
          isEmpty: _StoreBase._emptyList,
        ),
      ),
      () => boletaLegacyOf(year, periodo),
      (value) => _boletaLegacy[key] = value,
      cached: () => _cache.getBoletaLegacy(year.toString(), periodo.toString()),
      persist: (data) async {
        _checkGrades(data.map((n) => (n.subject, n.currentGradeText)));
        await _cache.saveBoletaLegacy(
          year.toString(),
          periodo.toString(),
          data,
        );
      },
      operationName: 'loadBoletaLegacy:$key',
      ttl: FreshnessTtl.grades,
      force: force,
    );
  }

  Future<void> loadBoleta(int year, int periodo, {bool force = false}) async {
    final key = '$year-$periodo';
    await _wrap<List<ReportCardCourse>>(
      () => _resolveOrEmpty(
        Resolver<List<ReportCardCourse>>(
          sources: _intra((r) => r.boleta(year, periodo)),
          merge: MergeStrategies.firstWins,
          stopAfterFirst: true,
          isEmpty: _StoreBase._emptyList,
        ),
      ),
      () => boletaOf(year, periodo),
      (value) => _boleta[key] = value,
      cached: () => _cache.getBoleta(year.toString(), periodo.toString()),
      persist: (data) async {
        _checkGrades(data.map((c) => (c.name, c.promedioText)));
        await _cache.saveBoleta(year.toString(), periodo.toString(), data);
        if (_scope.isCurrent) {
          unawaited(_prefetchDetalles(year, periodo, data, force: force));
        }
      },
      operationName: 'loadBoleta:$key',
      ttl: FreshnessTtl.grades,
      force: force,
    );
  }

  /// Precarga el detalle de los cursos en proceso con concurrencia acotada
  /// (3 workers simultáneos) para mostrar el promedio decimal exacto sin
  /// saturar la Intranet.
  Future<void> _prefetchDetalles(
    int year,
    int periodo,
    List<ReportCardCourse> courses, {
    bool force = false,
  }) => _scope.run(() async {
    final targets = courses
        .where(
          (c) =>
              c.inProgress &&
              (force || !(_detalle[c.enrollmentSubjectId]?.hasValue ?? false)),
        )
        .toList();
    if (targets.isEmpty) return;

    const maxConcurrency = 3;
    var index = 0;

    Future<void> worker() async {
      while (true) {
        if (!_scope.isCurrent) return;
        final i = index++;
        if (i >= targets.length) return;
        await loadDetalle(
          year,
          periodo,
          targets[i].enrollmentSubjectId,
          force: force,
        );
      }
    }

    final count = targets.length < maxConcurrency
        ? targets.length
        : maxConcurrency;
    await Future.wait([for (var w = 0; w < count; w++) worker()]);
  });

  Future<void> loadDetalle(
    int year,
    int periodo,
    String enrollmentSubjectId, {
    bool force = false,
  }) => _singleFlight<void>(
    'detalle:$year-$periodo:$enrollmentSubjectId',
    () => _scope.run(() async {
      final id = enrollmentSubjectId;
      if (!force && (_detalle[id]?.loading ?? false)) return;
      _detalle[id] = AsyncValue.loading(_detalle[id]?.value);
      _notify();
      try {
        final data = await Resolver<CourseGradeDetail>(
          sources: _intra((r) => r.detalleCurso(year, periodo, id)),
          merge: MergeStrategies.firstWins,
          stopAfterFirst: true,
        ).load();
        if (!_scope.isCurrent) return;
        _detalle[id] = AsyncValue.data(data);
      } catch (e) {
        if (!_scope.isCurrent) return;
        _detalle[id] = AsyncValue.failure(e, _detalle[id]?.value);
      }
      _notify();
    }),
  );

  Future<List<RecordCourse>?> loadRecord({bool force = false}) =>
      _wrap<List<RecordCourse>>(
        () {
          final codest = profile.value?.id.isNotEmpty == true
              ? profile.value!.id
              : AppStorage.instance.credUser ?? '';
          return Resolver<List<RecordCourse>>(
            sources: _intra((r) => r.recordAcademico(codest)),
            merge: MergeStrategies.firstWins,
            stopAfterFirst: true,
            isEmpty: _StoreBase._emptyList,
          ).load();
        },
        () => record,
        (v) => record = v,
        operationName: 'loadRecord',
        ttl: FreshnessTtl.record,
        force: force,
      );

  Future<EnrollmentCertificate?> loadCertificate({int? year, int? periodo}) {
    final p = periodoActivo;
    final a = year ?? p?.year ?? 0;
    final per = periodo ?? p?.number ?? 0;
    return _wrap(
      () => Resolver<EnrollmentCertificate>(
        sources: _intra((r) => r.constanciaMatricula(a, per)),
        merge: MergeStrategies.firstWins,
        stopAfterFirst: true,
      ).load(),
      () => certificate,
      (v) => certificate = v,
      operationName: 'loadCertificate:$a:$per',
    );
  }

  Future<List<Publication>?> loadPublications({bool force = false}) => _wrap(
    _sigma.publications,
    () => publications,
    (v) => publications = v,
    operationName: 'loadPublications',
    ttl: FreshnessTtl.publications,
    force: force,
  );

  Future<WifiCredential?> loadWifi() => _wrap<WifiCredential>(
    () async {
      final w = await _sigma.wifiCredencial();
      return w ?? const WifiCredential(username: '', password: '');
    },
    () => wifi,
    (v) => wifi = v,
    operationName: 'loadWifi',
  );

  Future<GradesCount?> loadGradesCount() async {
    final p = periodoActivo;
    if (p == null) return null;
    return _wrap<GradesCount>(
      () async {
        final c = await _sigma.gradesCount(p.year, p.number);
        return c ??
            const GradesCount(
              approved: 0,
              disapproved: 0,
              pending: 0,
              total: 0,
            );
      },
      () => gradesCount,
      (v) => gradesCount = v,
      operationName: 'loadGradesCount:${p.year}:${p.number}',
      ttl: FreshnessTtl.grades,
    );
  }

  Future<List<CourseGrade>?> loadNotas(int year, int periodo) {
    final key = '$year-$periodo';
    return _wrap<List<CourseGrade>>(
      () => Resolver<List<CourseGrade>>(
        sources: [
          ..._intra((r) => r.boletaLegacy(year, periodo)),
          _sigmaSource('sigma', () => _sigma.notasPeriodo(year, periodo)),
        ],
        merge: MergeStrategies.firstWins,
        stopAfterFirst: true,
        isEmpty: _StoreBase._emptyList,
      ).load(),
      () => notasOf(year, periodo),
      (v) => _notasByPeriodo[key] = v,
      cached: () => _cache.getBoletaLegacy(year.toString(), periodo.toString()),
      persist: (v) =>
          _cache.saveBoletaLegacy(year.toString(), periodo.toString(), v),
      operationName: 'loadNotas:$key',
      ttl: FreshnessTtl.grades,
    );
  }
}
