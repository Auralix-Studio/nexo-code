part of '../app_store.dart';

/// Pagos del estudiante (100 % Intranet UPLA): pensiones pendientes, vencidas
/// + matrícula vencida, tasas, historial de operaciones y cronograma de pagos.
/// Respetan [FreshnessTtl.payments] salvo con `force`.
mixin _PaymentsStore on _StoreBase {
  AsyncValue<List<Payment>> pendingInstallments = const AsyncValue.idle();
  AsyncValue<List<Payment>> intranetInstallments = const AsyncValue.idle();
  AsyncValue<List<Fee>> tasas = const AsyncValue.idle();
  AsyncValue<List<PaymentRecord>> historico = const AsyncValue.idle();
  AsyncValue<PaymentSchedule> paymentSchedule = const AsyncValue.idle();

  late final Resolver<List<Payment>> _cuotasRes = Resolver(
    sources: [..._intra((r) => r.pensionesPendientes())],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  late final Resolver<List<Payment>> _vencidasRes = Resolver(
    sources: [
      ..._intra((r) async {
        final results = await Future.wait([
          r.pensionesVencidas(),
          r.matriculaVencida(),
        ]);
        return results.expand((e) => e).toList();
      }),
    ],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  late final Resolver<List<Fee>> _tasasRes = Resolver(
    sources: [..._intra((r) => r.tasasIntranet())],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  late final Resolver<List<PaymentRecord>> _historicoRes = Resolver(
    sources: [..._intra((r) => r.historicoPagos())],
    merge: MergeStrategies.firstWins,
    stopAfterFirst: true,
    isEmpty: _StoreBase._emptyList,
  );

  void _clearPayments() {
    pendingInstallments = const AsyncValue.idle();
    intranetInstallments = const AsyncValue.idle();
    tasas = const AsyncValue.idle();
    historico = const AsyncValue.idle();
    paymentSchedule = const AsyncValue.idle();
  }

  Future<List<Payment>?> loadCuotasPendientes({bool force = false}) => _wrap(
    () {
      if (force) _intranet?.clearCache();
      return _resolveOrEmpty(_cuotasRes);
    },
    () => pendingInstallments,
    (v) => pendingInstallments = v,
    cached: () => _cache.getPagos(),
    persist: (v) => _cache.savePagos(v),
    operationName: 'loadCuotasPendientes',
    ttl: FreshnessTtl.payments,
    force: force,
  );

  /// Cargos vencidos, matrícula incluida.
  Future<List<Payment>?> loadCuotasIntranet({bool force = false}) => _wrap(
    () {
      if (force) _intranet?.clearCache();
      return _resolveOrEmpty(_vencidasRes);
    },
    () => intranetInstallments,
    (v) => intranetInstallments = v,
    operationName: 'loadCuotasIntranet',
    ttl: FreshnessTtl.payments,
    force: force,
  );

  Future<List<Fee>?> loadTasas({bool force = false}) => _wrap(
    () {
      if (force) _intranet?.clearCache();
      return _resolveOrEmpty(_tasasRes);
    },
    () => tasas,
    (v) => tasas = v,
    operationName: 'loadTasas',
    ttl: FreshnessTtl.payments,
    force: force,
  );

  Future<List<PaymentRecord>?> loadHistorico({bool force = false}) => _wrap(
    () {
      if (force) _intranet?.clearCache();
      return _resolveOrEmpty(_historicoRes);
    },
    () => historico,
    (v) => historico = v,
    operationName: 'loadHistorico',
    ttl: FreshnessTtl.payments,
    force: force,
  );

  Future<PaymentSchedule?> loadPaymentSchedule() => _wrap(
    () => Resolver<PaymentSchedule>(
      sources: _intra((r) => r.cronogramaPagos()),
      merge: MergeStrategies.firstWins,
      stopAfterFirst: true,
    ).load(),
    () => paymentSchedule,
    (v) => paymentSchedule = v,
    operationName: 'loadPaymentSchedule',
  );
}
