import '../models/car_status.dart';
import '../models/remote_event.dart';
import 'remote_api.dart';
import 'remote_transport.dart';

class WifiRemoteTransport implements RemoteTransport {
  WifiRemoteTransport({
    required this.host,
    required this.port,
  }) : _api = RemoteApi(host: host, port: port);

  final String host;
  final int port;
  final RemoteApi _api;

  @override
  String get label => 'Wi-Fi';

  @override
  String get displayName => '$host:$port';

  @override
  bool get isConnected => _api.isSocketConnected;

  @override
  Stream<RemoteEvent> get events => _api.events;

  @override
  Future<void> connect() async {
    _api.connectWebSocket();
  }

  @override
  Future<bool> health() => _api.health();

  @override
  Future<CarStatus> getStatus() => _api.getStatus();

  @override
  Future<CarStatus?> startCar() => _api.startCar();

  @override
  Future<void> stopCar() async {
    if (isConnected) {
      _api.sendStopFrameSafely();
    }
    await _api.stopCar();
  }

  @override
  Future<void> disarmCar() async {
    if (isConnected) {
      _api.sendStopFrameSafely();
    }
    await _api.disarmCar();
  }

  @override
  Future<void> estopCar() async {
    if (isConnected) {
      _api.sendEstop();
    }
    await _api.estopCar();
  }

  @override
  void sendControl({
    required int vx,
    required int vy,
    required int wz,
    required double speedScale,
  }) {
    _api.sendControl(
      vx: vx,
      vy: vy,
      wz: wz,
      speedScale: speedScale,
    );
  }

  @override
  void sendStop() => _api.sendStop();

  @override
  void sendEstop() => _api.sendEstop();

  @override
  void sendHeartbeat() => _api.sendHeartbeat();

  @override
  void disconnect({bool sendStop = true}) {
    _api.disconnect(sendStop: sendStop);
  }
}
