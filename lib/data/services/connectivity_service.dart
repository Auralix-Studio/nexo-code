import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:nexo/core/config.dart';

enum ServerStatus { online, offline, degraded }

/// Estado de la red y de los servidores universitarios de la UPLA:
/// - **Docentes**: SIGMA (`sigma.upla.edu.pe`).
/// - **Estudiantes**: Intranet (`intranet.upla.edu.pe`), Centro de Idiomas
///   (`services.upla.edu.pe` / `apidiomas.upla.edu.pe`) y SIGMA.
///
/// Sondea cada [pingInterval] solo en primer plano (se pausa al minimizar o
/// pasar a segundo plano), al volver y tras un error de red (con separación
/// mínima de [minPingGap]).
class ConnectivityService extends ChangeNotifier {
  ConnectivityService({
    Connectivity? connectivity,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : _connectivity = connectivity ?? Connectivity(),
       _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _clock = clock ?? DateTime.now;

  /// Cada cuánto se revisan los servidores con la app en primer plano.
  static const pingInterval = Duration(minutes: 3);

  /// Separación mínima entre pings fuera del intervalo (al volver o tras un
  /// error de red), para que varias fallas simultáneas no disparen varios.
  static const minPingGap = Duration(seconds: 20);

  final Connectivity _connectivity;
  final DateTime Function() _clock;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  bool _foreground = true;
  bool _started = false;
  bool _disposed = false;
  bool _teacherMode = false;
  int _healthRevision = 0;
  int _pings = 0;
  DateTime? _lastPing;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _timer;

  bool _hasInternet = false;
  ServerStatus _sigmaStatus = ServerStatus.offline;
  ServerStatus _intranetStatus = ServerStatus.offline;
  ServerStatus _idiomasAuthStatus = ServerStatus.offline;
  ServerStatus _idiomasApiStatus = ServerStatus.offline;

  /// Cantidad de ciclos de diagnóstico ejecutados (para pruebas).
  @visibleForTesting
  int get pingCount => _pings;

  /// Completer que se resuelve cuando el primer health-check termina.
  final Completer<void> _firstCheckCompleter = Completer<void>();
  final Completer<void> _networkReadyCompleter = Completer<void>();

  /// La interfaz de red ya fue consultada; los diagnósticos HTTP pueden seguir
  /// pendientes. Permite cargar datos sin esperar al servidor más lento.
  Future<void> get networkReady => _networkReadyCompleter.future;

  /// Future que se resuelve al completar el primer chequeo de conectividad.
  Future<void> get firstCheckDone => _firstCheckCompleter.future;

  /// `true` una vez que el primer health-check haya terminado.
  bool get firstCheckCompleted => _firstCheckCompleter.isCompleted;

  bool get hasInternet => _hasInternet;
  bool get isTeacherMode => _teacherMode;
  ServerStatus get sigmaStatus => _sigmaStatus;
  ServerStatus get intranetStatus => _intranetStatus;
  ServerStatus get idiomasAuthStatus => _idiomasAuthStatus;
  ServerStatus get idiomasApiStatus => _idiomasApiStatus;

  /// Estado agregado del Centro de Idiomas (auth + API).
  ServerStatus get idiomasStatus {
    if (_idiomasAuthStatus == ServerStatus.offline ||
        _idiomasApiStatus == ServerStatus.offline) {
      return ServerStatus.offline;
    }
    if (_idiomasAuthStatus == ServerStatus.degraded ||
        _idiomasApiStatus == ServerStatus.degraded) {
      return ServerStatus.degraded;
    }
    return ServerStatus.online;
  }

  /// Para docentes solo importa SIGMA; para estudiantes, Intranet y SIGMA.
  bool get isFullyOnline {
    if (!_hasInternet) return false;
    if (_teacherMode) return _sigmaStatus == ServerStatus.online;
    return _intranetStatus == ServerStatus.online &&
        _sigmaStatus == ServerStatus.online;
  }

  bool get isSigmaOnline => _hasInternet && _sigmaStatus == ServerStatus.online;
  bool get isIntranetOnline =>
      _hasInternet && _intranetStatus == ServerStatus.online;

  bool _isChecking = false;
  bool get isChecking => _isChecking;

  /// Ajusta qué servidores se diagnostican según el rol activo:
  /// docentes → solo SIGMA; estudiantes → Intranet, SIGMA e Idiomas.
  void setTeacherMode(bool isTeacher) {
    if (_teacherMode == isTeacher) return;
    _teacherMode = isTeacher;
    if (_started && _foreground && _hasInternet) {
      unawaited(_healthCheck());
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> start() async {
    if (_disposed) return;
    await _subscription?.cancel();
    if (_disposed) return;
    _timer?.cancel();
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      _handleConnectivityChange(results);
    });
    try {
      final initialResults = await _connectivity.checkConnectivity();
      await _handleConnectivityChange(initialResults);
    } finally {
      if (!_networkReadyCompleter.isCompleted) {
        _networkReadyCompleter.complete();
      }
      if (!_firstCheckCompleter.isCompleted) {
        _firstCheckCompleter.complete();
      }
    }
    if (_disposed) return;
    _started = true;
    _startTimer();
  }

  /// Escucha el ciclo de vida de la app para pausar el ping en segundo plano
  /// (minimizada en Windows incluida). Lo llama `main`.
  void bindLifecycle() {
    _lifecycle ??= AppLifecycleListener(onStateChange: handleLifecycle);
  }

  /// `inactive` sigue siendo visible (en Windows, ventana sin foco); solo
  /// `hidden`/`paused`/`detached` cuentan como segundo plano.
  void handleLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        setForeground(true);
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        setForeground(false);
    }
  }

  bool get isForeground => _foreground;

  /// En segundo plano se detiene el ping; al volver se revisa en el acto y
  /// se reanuda el intervalo.
  void setForeground(bool foreground) {
    if (_disposed || foreground == _foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (!_started) return;
    _startTimer();
    _pingSoon();
  }

  /// Una petición falló por la red: se revisa el estado ahora (con un mínimo
  /// de [minPingGap] entre revisiones).
  void reportNetworkError() {
    if (_disposed || !_started || !_foreground) return;
    _pingSoon();
  }

  void _pingSoon() {
    final last = _lastPing;
    if (last != null && _clock().difference(last) < minPingGap) return;
    unawaited(_healthCheck());
  }

  void _startTimer() {
    _timer?.cancel();
    if (!_foreground) return;
    _timer = Timer.periodic(pingInterval, (_) {
      if (_hasInternet) _healthCheck();
    });
  }

  Future<void> checkNow() async {
    if (_disposed || _isChecking) return;
    _isChecking = true;
    notifyListeners();
    try {
      final results = await _connectivity.checkConnectivity();
      if (_disposed) return;
      _hasInternet =
          results.isNotEmpty && !results.contains(ConnectivityResult.none);
      await _healthCheck();
    } finally {
      _isChecking = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _handleConnectivityChange(
    List<ConnectivityResult> results,
  ) async {
    if (_disposed) return;
    final hasNet =
        results.isNotEmpty && !results.contains(ConnectivityResult.none);
    _hasInternet = hasNet;
    if (!_networkReadyCompleter.isCompleted) {
      _networkReadyCompleter.complete();
    }
    await _healthCheck();
  }

  Future<void> _healthCheck() async {
    if (_disposed) return;
    final revision = ++_healthRevision;
    if (!_hasInternet) {
      _sigmaStatus = ServerStatus.offline;
      _intranetStatus = ServerStatus.offline;
      _idiomasAuthStatus = ServerStatus.offline;
      _idiomasApiStatus = ServerStatus.offline;
      notifyListeners();
      return;
    }
    _lastPing = _clock();
    _pings++;

    if (_teacherMode) {
      final sigma = await _pingServer(Uri.parse(AppConfig.apiBaseUrl));
      if (_disposed || revision != _healthRevision) return;
      _sigmaStatus = sigma;
      if (sigma != ServerStatus.offline) _hasInternet = true;
      notifyListeners();
      return;
    }

    final results = await Future.wait([
      _pingServer(Uri.parse(AppConfig.apiBaseUrl)),
      _pingServer(Uri.parse(AppConfig.intranetBaseUrl)),
      _pingServer(Uri.parse(AppConfig.idiomasAuthBaseUrl)),
      _pingServer(Uri.parse(AppConfig.idiomasApiBaseUrl)),
    ]);
    // Una respuesta de la red anterior no debe reactivar la conexión después
    // de perderla, ni notificar a un servicio que ya fue destruido.
    if (_disposed || revision != _healthRevision) return;
    _sigmaStatus = results[0];
    _intranetStatus = results[1];
    _idiomasAuthStatus = results[2];
    _idiomasApiStatus = results[3];

    if (results.any((s) => s != ServerStatus.offline)) {
      _hasInternet = true;
    }
    notifyListeners();
  }

  Future<ServerStatus> _pingServer(Uri uri) async {
    final stopwatch = Stopwatch()..start();
    const browserUa =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0 Safari/537.36';
    try {
      final response = await _httpClient
          .get(uri, headers: const {'User-Agent': browserUa})
          .timeout(const Duration(seconds: 6));
      stopwatch.stop();
      if (response.statusCode >= 500) return ServerStatus.offline;
      if (stopwatch.elapsedMilliseconds > 3000) return ServerStatus.degraded;
      return ServerStatus.online;
    } catch (_) {
      return ServerStatus.offline;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _healthRevision++;
    _subscription?.cancel();
    _timer?.cancel();
    _lifecycle?.dispose();
    if (_ownsHttpClient) _httpClient.close();
    super.dispose();
  }
}
