part of '../app_store.dart';

/// Infraestructura común de [AppStore]: dependencias directas contra la UPLA,
/// single-flight, constructores de fuentes para [Resolver], caché con frescura
/// (TTL) y notificación agrupada por microtask.
abstract class _StoreBase extends ChangeNotifier {
  _StoreBase(
    SigmaRepository sigma, {
    required CacheManager cache,
    required ErrorHandler errorHandler,
    required ConnectivityService connectivity,
    IntranetRepository? intranet,
    TeacherRepository? teacher,
    IdiomasRepository? idiomas,
    SessionScope? scope,
  }) : _sigma = sigma,
       _intranet = intranet,
       _teacher = teacher,
       _idiomas = idiomas,
       _scope = scope ?? SessionScope(),
       _cache = cache,
       _errorHandler = errorHandler,
       _connectivity = connectivity;

  final SigmaRepository _sigma;
  final IntranetRepository? _intranet;
  final TeacherRepository? _teacher;
  final IdiomasRepository? _idiomas;
  final CacheManager _cache;
  final ErrorHandler _errorHandler;
  final ConnectivityService _connectivity;
  final SessionScope _scope;

  final _inFlight = <String, Future<Object?>>{};
  final _freshness = <String, DataFreshness>{};
  DataFreshness? freshnessOf(String operation) => _freshness[operation];

  /// Reloj de las marcas de frescura (las pruebas lo adelantan).
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// [operation] tiene datos en pantalla descargados hace menos de [ttl].
  bool _isFresh(String operation, Duration? ttl, {bool hasValue = true}) =>
      ttl != null &&
      hasValue &&
      FreshnessTtl.isFresh(_freshness[operation], ttl, clock());

  /// Operaciones que resolvieron vía caché mientras el primer chequeo de
  /// conectividad aún no había terminado. `retryFailedEssentials` las
  /// reintenta cuando vuelve la conexión.
  final Set<String> _startupCacheOps = {};

  void _resetBase() {
    _inFlight.clear();
    _freshness.clear();
    _startupCacheOps.clear();
  }

  Future<T> _singleFlight<T>(String key, Future<T> Function() action) {
    _scope.check();
    final existing = _inFlight[key];
    if (existing != null) return existing.then((value) => value as T);
    final completer = Completer<T>();
    final future = completer.future;
    _inFlight[key] = future;
    () async {
      try {
        completer.complete(await action());
      } catch (e, stack) {
        completer.completeError(e, stack);
      } finally {
        if (identical(_inFlight[key], future)) _inFlight.remove(key);
      }
    }();
    return future;
  }

  Future<DateTime?> _savedUpdate(String operation) async {
    try {
      final stamp = await _cache.updatedAtFor(operation);
      if (stamp != null) return stamp;
    } catch (_) {}
    final value = AppStorage.instance.getCache('updated:$operation');
    return value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
  }

  /// Fuente SIGMA para [Resolver].
  DataSource<T> _sigmaSource<T>(SourceId id, Future<T> Function() fn) =>
      DataSource(
        id: id,
        fetch: () {
          _scope.check();
          return fn();
        },
      );

  /// Fuente Intranet UPLA (estudiantes) para [Resolver]. Garantiza sesión
  /// PHP activa con las credenciales guardadas antes de consultar.
  List<DataSource<T>> _intra<T>(Future<T> Function(IntranetRepository) fn) {
    final r = _intranet;
    if (r == null) return const [];
    return [
      DataSource(
        id: 'intranet',
        available: () async {
          _scope.check();
          final s = AppStorage.instance;
          return s.credUser != null && s.credPass != null;
        },
        fetch: () async {
          _scope.check();
          final s = AppStorage.instance;
          final ok = await r.ensureSession(s.credUser!, s.credPass!);
          _scope.check();
          if (!ok) throw const NetworkException('Sesión Intranet falló.');
          return fn(r);
        },
      ),
    ];
  }

  static bool _emptyList(List<dynamic> l) => l.isEmpty;

  /// Resuelve una lista devolviendo `[]` cuando ninguna fuente falló pero
  /// todas respondieron vacío (p. ej. sin cuotas pendientes ni matrícula).
  Future<List<T>> _resolveOrEmpty<T>(Resolver<List<T>> r) async {
    try {
      return await r.load();
    } on NoDataAvailableException catch (e) {
      if (e.cause == null) return const [];
      rethrow;
    }
  }

  Future<void> _setStorageCache(String key, Object data) {
    _scope.check();
    return AppStorage.instance.setCache(key, data);
  }

  bool _disposed = false;
  bool _notifyQueued = false;

  /// Agrupa en una sola notificación todos los cambios hechos en el mismo
  /// ciclo del event loop: el inicio lanza varias cargas en paralelo y cada
  /// notificación reconstruye las pantallas y sincroniza widgets/alarmas.
  void _notify() {
    if (_disposed || !_scope.isCurrent || _notifyQueued) return;
    _notifyQueued = true;
    scheduleMicrotask(() {
      _notifyQueued = false;
      if (_disposed) return;
      final phase = SchedulerBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.persistentCallbacks ||
          phase == SchedulerPhase.midFrameMicrotasks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed) notifyListeners();
        });
      } else {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Carga remota con respaldo en caché, single-flight por [operationName],
  /// marca de frescura (TTL) y persistencia de lo que llegó de la red.
  Future<T?> _wrap<T>(
    Future<T> Function() remote,
    AsyncValue<T> Function() get,
    void Function(AsyncValue<T>) set, {
    Future<T?> Function()? cached,
    Future<void> Function(T value)? persist,
    required String operationName,
    Duration? ttl,
    bool force = false,
  }) {
    final current = get();
    if (!force &&
        !current.loading &&
        _isFresh(operationName, ttl, hasValue: current.hasValue)) {
      return Future.value(current.value);
    }
    return _load(
      remote,
      get,
      set,
      cached: cached,
      persist: persist,
      operationName: operationName,
    );
  }

  Future<T?> _load<T>(
    Future<T> Function() remote,
    AsyncValue<T> Function() get,
    void Function(AsyncValue<T>) set, {
    Future<T?> Function()? cached,
    Future<void> Function(T value)? persist,
    required String operationName,
  }) => _singleFlight(
    operationName,
    () => _scope.run(() async {
      final previous = _freshness[operationName];
      _freshness[operationName] = DataFreshness(
        updatedAt: previous?.updatedAt,
        fromCache: previous?.fromCache ?? false,
        refreshing: true,
      );
      set(AsyncValue.loading(get().value));
      _notify();
      try {
        var fromCache = false;
        final v = await _errorHandler.withFallback<T>(
          remote: remote,
          cached: () async {
            final result = await cached?.call();
            if (result != null) fromCache = true;
            return result;
          },
          operationName: operationName,
        );
        if (!_scope.isCurrent) return null;
        if (!_connectivity.firstCheckCompleted && !_connectivity.hasInternet) {
          _startupCacheOps.add(operationName);
        }
        final updatedAt = fromCache
            ? await _savedUpdate(operationName)
            : clock();
        if (!_scope.isCurrent) return null;
        _freshness[operationName] = DataFreshness(
          updatedAt: updatedAt,
          fromCache: fromCache,
        );
        set(AsyncValue.data(v));
        _notify();
        if (!_scope.isCurrent) return null;
        if (!fromCache && persist != null) {
          await persist(v);
          _scope.check();
          await _setStorageCache(
            'updated:$operationName',
            updatedAt!.millisecondsSinceEpoch,
          );
        }
        if (!_scope.isCurrent) return null;
        return v;
      } catch (e) {
        if (!_scope.isCurrent) return null;
        _freshness[operationName] = DataFreshness(
          updatedAt: _freshness[operationName]?.updatedAt,
          fromCache: true,
          failed: true,
        );
        set(AsyncValue.failure(e, get().value));
        _notify();
        return null;
      }
    }),
  );

  /// Muestra lo guardado en caché mientras no haya nada cargado ni cargando.
  Future<void> _hydrate<T>(
    String operation,
    Future<T?> Function() read,
    AsyncValue<T> Function() get,
    void Function(AsyncValue<T>) set,
  ) async {
    final previous = get();
    if (previous.hasValue || previous.loading) return;
    try {
      final value = await read();
      if (!_scope.isCurrent || !identical(previous, get()) || value == null) {
        return;
      }
      final updatedAt = await _savedUpdate(operation);
      if (!_scope.isCurrent || !identical(previous, get())) return;
      set(AsyncValue.data(value));
      _freshness[operation] = DataFreshness(
        updatedAt: updatedAt,
        fromCache: true,
      );
      _notify();
    } catch (_) {
      // Un caché no disponible nunca debe impedir la carga remota posterior.
    }
  }
}
