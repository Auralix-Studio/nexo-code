import 'package:flutter/foundation.dart';
import 'package:nexo/core/errors.dart';
import 'package:nexo/data/remote/sigma_client.dart';
import 'package:nexo/data/repositories/json_helpers.dart';
import 'package:nexo/domain/models.dart';
import 'package:nexo/domain/unified_models.dart';

/// Acceso al módulo docente de SIGMA (`https://sigma.upla.edu.pe/api`).
/// El contrato de cada endpoint (ruta, parámetros y forma de los envíos) está
/// tomado del cliente oficial (`sigma.upla.edu.pe`); ver
/// `docs/evaluacion-endpoints-docente.md`.
class TeacherRepository {
  TeacherRepository(this._api);
  final SigmaClient _api;

  /// Unidades que SIGMA oculta en la pantalla de asistencia.
  static const _attendanceHiddenUnits = {212, 214, 215, 115, 116};

  Future<TeacherInfo?> infoDocente() async {
    // El perfil del propio docente sale de `Login/GetDatosEntidad`.
    // `Docente/GetInfoDocenteV1` es administrativo y exige `?filtro=`.
    final res = await _api.get<TeacherInfo>(
      'Login/GetDatosEntidad',
      decode: (raw) {
        if (raw is! Map) {
          return const TeacherInfo(code: '', firstName: '', lastName: '');
        }
        final j = raw.cast<String, dynamic>();
        final depMap = jsonMap(j['dependencia']);
        return TeacherInfo(
          code: jsonString(j['codigo']),
          firstName: jsonString(j['nombres']),
          lastName: jsonString(j['apellidos']),
          faculty: depMap['facultad']?.toString(),
          specialty: (depMap['cargo'] ?? depMap['condicion'])?.toString(),
        );
      },
    );
    return res.data;
  }

  /// Secciones a cargo. Combina `GetAsignaturaDocente?modo=Notas` (ids para
  /// notas) con `modo=Asistencia` (ids de horario para asistencia, horario,
  /// aula, modalidad). Si la segunda falla, las secciones siguen sirviendo para
  /// notas.
  Future<List<TeacherSubject>> asignaturas() async {
    final notasF = _api.get<List<Map<String, dynamic>>>(
      'Docente/GetAsignaturaDocente',
      query: const {'modo': 'Notas'},
      decode: jsonMaps,
    );
    final asisF = _api
        .get<List<Map<String, dynamic>>>(
          'Docente/GetAsignaturaDocente',
          query: const {'modo': 'Asistencia'},
          decode: jsonMaps,
        )
        .then((r) => r.data ?? const <Map<String, dynamic>>[])
        .catchError((Object _) => const <Map<String, dynamic>>[]);
    final notas = (await notasF).data ?? const [];
    final asis = await asisF;
    return mergeAsignaturas(notas, asis);
  }

  /// Cruza cada sección de `modo=Notas` con su par de `modo=Asistencia` por
  /// NRC; si hay varias con el mismo NRC, desempata por sección y carrera.
  /// Deduplica para garantizar que una sección no se repita si SIGMA devuelve
  /// múltiples registros para la misma asignatura/sección.
  @visibleForTesting
  static List<TeacherSubject> mergeAsignaturas(
    List<Map<String, dynamic>> notas,
    List<Map<String, dynamic>> asistencia,
  ) {
    String norm(Object? v) => (v ?? '').toString().trim().toUpperCase();
    final used = <int>{};
    final rawList = <TeacherSubject>[];
    for (final n in notas) {
      final base = TeacherSubject.fromJson(n);
      var best = -1;
      var bestScore = -1;
      for (var i = 0; i < asistencia.length; i++) {
        if (used.contains(i)) continue;
        final a = asistencia[i];
        if (norm(a['nrc']) != norm(n['nrc'])) continue;
        var score = 0;
        if (norm(a['seccion']) == norm(n['seccion'])) score += 2;
        if (norm(a['carrera']).startsWith(norm(n['carrera']))) score += 1;
        if (score > bestScore) {
          best = i;
          bestScore = score;
        }
      }
      if (best >= 0) {
        used.add(best);
        rawList.add(base.mergeAttendance(asistencia[best]));
      } else {
        rawList.add(base);
      }
    }

    // Incluir asignaturas presentes solo en modo=Asistencia.
    for (var i = 0; i < asistencia.length; i++) {
      if (used.contains(i)) continue;
      final a = asistencia[i];
      rawList.add(TeacherSubject.fromJson(a).mergeAttendance(a));
    }

    // Deduplicación: agrupa y fusiona secciones repetidas.
    final deduped = <String, TeacherSubject>{};
    for (final s in rawList) {
      final key = s.id.isNotEmpty
          ? s.id
          : '${norm(s.nrc)}|${norm(s.section)}|${norm(s.carrera)}';

      final existing =
          deduped[key] ??
          ((s.nrc.isNotEmpty && s.section.isNotEmpty)
              ? deduped.values
                    .where(
                      (e) =>
                          norm(e.nrc) == norm(s.nrc) &&
                          norm(e.section) == norm(s.section) &&
                          (e.carrera.isEmpty ||
                              s.carrera.isEmpty ||
                              norm(e.carrera) == norm(s.carrera)),
                    )
                    .firstOrNull
              : null);

      if (existing == null) {
        deduped[key] = s;
      } else {
        final existingKey = existing.id.isNotEmpty
            ? existing.id
            : '${norm(existing.nrc)}|${norm(existing.section)}|${norm(existing.carrera)}';

        final combinedBlocks = [
          ...existing.blocks,
          for (final b in s.blocks)
            if (!existing.blocks.any(
              (eb) =>
                  eb.weekday == b.weekday &&
                  eb.start == b.start &&
                  eb.end == b.end,
            ))
              b,
        ];

        deduped[existingKey] = TeacherSubject(
          id: existing.id.isNotEmpty ? existing.id : s.id,
          code: existing.code.isNotEmpty ? existing.code : s.code,
          subject: existing.subject.isNotEmpty ? existing.subject : s.subject,
          section: existing.section.isNotEmpty ? existing.section : s.section,
          periodo: existing.periodo.isNotEmpty ? existing.periodo : s.periodo,
          enrolledCount: existing.enrolledCount ?? s.enrolledCount,
          plan: existing.plan.isNotEmpty ? existing.plan : s.plan,
          nrc: existing.nrc.isNotEmpty ? existing.nrc : s.nrc,
          tipoCalif: existing.tipoCalif != 0 ? existing.tipoCalif : s.tipoCalif,
          asistenciaId: existing.asistenciaId.isNotEmpty
              ? existing.asistenciaId
              : s.asistenciaId,
          carrera: existing.carrera.isNotEmpty ? existing.carrera : s.carrera,
          modalidad: existing.modalidad.isNotEmpty
              ? existing.modalidad
              : s.modalidad,
          sede: existing.sede.isNotEmpty ? existing.sede : s.sede,
          local: existing.local.isNotEmpty ? existing.local : s.local,
          aula: existing.aula.isNotEmpty ? existing.aula : s.aula,
          ciclo: existing.ciclo.isNotEmpty ? existing.ciclo : s.ciclo,
          blocks: combinedBlocks,
        );
      }
    }

    return deduped.values.toList();
  }

  /// Horario del docente derivado de los bloques de [asignaturas] para no
  /// volver a pedir `GetAsignaturaDocente`.
  static List<ScheduleClass> scheduleFromSubjects(
    List<TeacherSubject> subjects,
  ) {
    final out = <ScheduleClass>[];
    for (final c in subjects) {
      final loc = ScheduleClass.parseLocation(c.aula);
      for (final b in c.blocks) {
        out.add(
          ScheduleClass(
            id: c.nrc,
            nrc: c.nrc,
            subject: c.displayName,
            modality: c.modalidad,
            section: c.section,
            level: c.ciclo,
            campus: c.sede,
            building: loc.building.isNotEmpty ? loc.building : c.local,
            room: loc.room,
            capacity: loc.capacity,
            note: c.carrera,
            teacher: '',
            weekday: b.weekday,
            dayName: b.dayName,
            startTime: b.start,
            endTime: b.end,
            typeCode: b.type,
          ),
        );
      }
    }
    return out;
  }

  /// Roster de la sección con notas (`NotasEstudianteResumenV1`).
  Future<List<TeacherStudent>> estudiantesSeccion({
    required String cleAuto,
    required int tipoCalif,
  }) => notasResumen(
    tipoCalificacion: tipoCalif == 0 ? '12' : tipoCalif.toString(),
    cleAuto: cleAuto,
  );

  Future<List<TeacherStudent>> notasResumen({
    required String tipoCalificacion,
    required String cleAuto,
  }) async {
    final res = await _api.get<List<TeacherStudent>>(
      'Docente/NotasEstudianteResumenV1',
      query: {'tipoCalificacion': tipoCalificacion, 'cleAuto': cleAuto},
      decode: (raw) => jsonMaps(raw).map(TeacherStudent.fromJson).toList(),
    );
    return res.data ?? const [];
  }

  // ── Catálogos ────────────────────────────────────────────────────────────

  Future<List<TeacherUnitCatalog>> _unidades({
    required int tipoCalif,
    required String cursal,
    required String asiId,
    required String cleAuto,
  }) async {
    final res = await _api.get<List<TeacherUnitCatalog>>(
      'Asignatura/getTipoUnidadesV2',
      query: {
        'tipoCalif': '${tipoCalif == 0 ? 12 : tipoCalif}',
        'cursal': cursal,
        'asi_id': asiId,
        'cle_auto': cleAuto,
      },
      decode: (raw) => jsonMaps(
        raw,
      ).map(TeacherUnitCatalog.fromJson).where((u) => u.id != 0).toList(),
    );
    return res.data ?? const [];
  }

  Future<List<TeacherUnitCatalog>> unidadesNotas(TeacherSubject c) => _unidades(
    tipoCalif: c.tipoCalif,
    cursal: '0',
    asiId: c.nrc,
    cleAuto: c.id,
  );

  Future<List<TeacherUnitCatalog>> unidadesAsistencia(TeacherSubject c) async {
    final list = await _unidades(
      tipoCalif: c.tipoCalif,
      cursal: c.attendanceCodSaltem.split(',').first.trim(),
      asiId: c.nrc,
      cleAuto: '0',
    );
    return list.where((u) => !_attendanceHiddenUnits.contains(u.id)).toList();
  }

  Future<List<GradeType>> tiposNota(int unidadId) async {
    final res = await _api.get<List<GradeType>>(
      'Asignatura/getTipoNota',
      query: {'tipoUnidad': '$unidadId'},
      decode: (raw) => jsonMaps(
        raw,
      ).map(GradeType.fromJson).where((t) => t.id != 0).toList(),
    );
    return res.data ?? const [];
  }

  /// Hora del servidor de SIGMA (hora de Lima). Si falla, hora local.
  Future<DateTime> horaServidor() async {
    try {
      final res = await _api.get<String>(
        'Docente/GetHora',
        decode: (raw) => raw?.toString() ?? '',
      );
      return parseServerTime(res.data ?? '') ?? DateTime.now();
    } catch (_) {
      return DateTime.now();
    }
  }

  /// `"2026-10-07T12:59:09.9331277-05:00"` → hora de pared de Lima, sin
  /// convertir a la zona del dispositivo.
  @visibleForTesting
  static DateTime? parseServerTime(String raw) {
    final m = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(raw.trim());
    if (m == null) return null;
    final p = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    return DateTime(p[0], p[1], p[2], p[3], p[4], p[5]);
  }

  // ── Asistencia de alumnos ────────────────────────────────────────────────

  Future<AttendanceSheet> asistencia(TeacherSubject c) async {
    final res = await _api.get<AttendanceSheet>(
      'Docente/GetAsistencia',
      query: {
        'plan': c.plan,
        'codSaltem': c.attendanceCodSaltem,
        'asignID': c.nrc,
      },
      decode: AttendanceSheet.fromJson,
    );
    return res.data ?? const AttendanceSheet([]);
  }

  Future<String?> registrarAsistencia({
    required DateTime fecha,
    required int unidadId,
    required List<({AttendanceStudent student, int state})> marks,
  }) async {
    final res = await _api.post<void>(
      'Docente/InsertaRegistroAsistencia',
      body: buildAttendanceInsert(
        fecha: fecha,
        unidadId: unidadId,
        marks: marks,
      ),
      decode: (_) {},
    );
    _requireSaved(res);
    return res.mensaje;
  }

  @visibleForTesting
  static Map<String, dynamic> buildAttendanceInsert({
    required DateTime fecha,
    required int unidadId,
    required List<({AttendanceStudent student, int state})> marks,
  }) {
    String two(int v) => v.toString().padLeft(2, '0');
    // SIGMA arma la hora sin ceros a la izquierda (`${h}:${m}:${s}`).
    final f =
        '${fecha.year}-${two(fecha.month)}-${two(fecha.day)} '
        '${fecha.hour}:${fecha.minute}:${fecha.second}';
    return {
      'fecha_asistencia': f,
      'asistencia': [
        for (final m in marks)
          {
            'matricula_asignatura_id': m.student.matriculaAsignaturaId,
            'estado_asist_id': m.student.isSuspended
                ? AttendanceCode.suspended
                : m.state,
            'cod_cursal': m.student.firstCodCursal,
            'tipo_unidad_id': unidadId,
          },
      ],
    };
  }

  Future<String?> actualizarAsistencia(
    List<({AttendanceMark mark, AttendanceStudent student, int state})>
    changes, {
    String? codCursal,
  }) async {
    final res = await _api.post<void>(
      'Docente/ActualizarRegistroAsistencia',
      body: buildAttendanceUpdate(changes, codCursal: codCursal),
      decode: (_) {},
    );
    _requireSaved(res);
    return res.mensaje;
  }

  @visibleForTesting
  static Map<String, dynamic> buildAttendanceUpdate(
    List<({AttendanceMark mark, AttendanceStudent student, int state})>
    changes, {
    String? codCursal,
  }) => {
    'asistencia': [
      for (final c in changes)
        {
          'asistencia_id': c.mark.asistenciaId,
          'matricula_asignatura_id': c.student.matriculaAsignaturaId,
          'cod_cursal': ?codCursal,
          'estado_asist_id': c.state,
        },
    ],
  };

  // ── Notas ────────────────────────────────────────────────────────────────

  Future<String?> insertarNotas(List<GradeWrite> rows) async {
    final res = await _api.post<void>(
      'Docente/InsertarNotas',
      body: {
        'Notas': [for (final r in rows) r.toInsertJson()],
      },
      decode: (_) {},
    );
    _requireSaved(res);
    return res.mensaje;
  }

  Future<String?> actualizarNotas(List<GradeWrite> rows) async {
    final res = await _api.post<void>(
      'Docente/UpdateNota',
      body: {
        'Notas': [for (final r in rows) r.toUpdateJson()],
      },
      decode: (_) {},
    );
    _requireSaved(res);
    return res.mensaje;
  }

  Future<({Uint8List bytes, String filename})> reporteAuxiliar(
    TeacherSubject c, {
    required String tipo,
  }) async {
    final r = await _api.getBytes(
      'Docente/GetReporteAuxiliar',
      query: {
        'codSaltem': c.id,
        'plan': c.plan,
        'asignID': c.nrc,
        'tipo': tipo,
        'tipoCalif': '${c.tipoCalif}',
      },
    );
    final safe = c.shortName.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
    return (
      bytes: r.bytes,
      filename: r.filename ?? 'Registro auxiliar $safe ${c.section}.$tipo',
    );
  }

  // ── Marcación del propio docente ─────────────────────────────────────────

  Future<List<VirtualClass>> clasesVirtuales() async {
    final res = await _api.get<List<VirtualClass>>(
      'Docente/getAsistenciaDocente',
      decode: (raw) => jsonMaps(raw).map(VirtualClass.fromJson).toList(),
    );
    return res.data ?? const [];
  }

  Future<String?> marcarVirtual(String codigo) async {
    final res = await _api.post<void>(
      'Docente/InsertaRegistroAsistenciaDocente',
      query: {'codigo': codigo},
      decode: (_) {},
    );
    _requireSaved(res);
    return res.mensaje;
  }

  Future<List<TeacherPunch>> historialMarcacion({
    required DateTime inicio,
    required DateTime fin,
    int pagina = 1,
  }) async {
    final res = await _api.get<List<TeacherPunch>>(
      'Docente/getHistorialMarcacion',
      query: {
        'fechaInicio': _ymd(inicio),
        'fechaFin': _ymd(fin),
        'pagina': '$pagina',
      },
      decode: (raw) => jsonMaps(raw).map(TeacherPunch.fromJson).toList(),
    );
    return res.data ?? const [];
  }

  Future<List<TeacherClassCompliance>> cumplimiento({
    required DateTime inicio,
    required DateTime fin,
    int pagina = 1,
  }) async {
    final res = await _api.get<List<TeacherClassCompliance>>(
      'Docente/getAsistenciaDiaria',
      query: {
        'fechaInicio': _ymd(inicio),
        'fechaFin': _ymd(fin),
        'pagina': '$pagina',
      },
      decode: (raw) =>
          jsonMaps(raw).map(TeacherClassCompliance.fromJson).toList(),
    );
    return res.data ?? const [];
  }

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  void _requireSaved(ApiEnvelope<void> result) {
    if (!result.success) {
      throw BadRequestException(
        result.mensaje ?? 'El servidor no confirmó el guardado.',
        status: 200,
      );
    }
  }
}
