import '../models/car_status.dart';
import '../models/remote_event.dart';

abstract class RemoteTransport {
  String get label;
  String get displayName;
  bool get isConnected;
  Stream<RemoteEvent> get events;

  Future<void> connect();
  Future<bool> health();
  Future<CarStatus> getStatus();
  Future<CarStatus?> startCar();
  Future<void> stopCar();
  Future<void> disarmCar();
  Future<void> estopCar();

  void sendControl({
    required int vx,
    required int vy,
    required int wz,
    required double speedScale,
  });
  void sendStop();
  void sendEstop();
  void sendHeartbeat();
  void disconnect({bool sendStop = true});
}
