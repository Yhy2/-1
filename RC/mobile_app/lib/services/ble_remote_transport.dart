import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../models/car_status.dart';
import '../models/remote_event.dart';
import 'remote_api.dart';
import 'remote_transport.dart';

class BleRemoteTransport implements RemoteTransport {
  BleRemoteTransport({
    required this.device,
    required String name,
  }) : _name = name.isEmpty ? 'AtlasCar-RC' : name;

  static final Guid serviceUuid =
      Guid('6e400001-b5a3-f393-e0a9-e50e24dcca9e');
  static final Guid rxCharacteristicUuid =
      Guid('6e400002-b5a3-f393-e0a9-e50e24dcca9e');
  static final Guid txCharacteristicUuid =
      Guid('6e400003-b5a3-f393-e0a9-e50e24dcca9e');

  final BluetoothDevice device;
  final String _name;
  final StreamController<RemoteEvent> _events =
      StreamController<RemoteEvent>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final StringBuffer _rxBuffer = StringBuffer();

  BluetoothCharacteristic? _rxCharacteristic;
  BluetoothCharacteristic? _txCharacteristic;
  CarStatus _lastStatus = const CarStatus(
    connected: false,
    serialOk: false,
    state: 'DISCONNECTED',
  );
  bool _connected = false;
  int _seq = 1;

  @override
  String get label => 'BLE';

  @override
  String get displayName => '$_name (${device.remoteId})';

  @override
  bool get isConnected => _connected;

  @override
  Stream<RemoteEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    final isSupported = await FlutterBluePlus.isSupported;
    if (!isSupported) {
      throw const RemoteApiException('BLE_UNSUPPORTED', 'BLE is not supported');
    }

    await FlutterBluePlus.adapterState
        .where((state) => state == BluetoothAdapterState.on)
        .first
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => throw const RemoteApiException(
            'BLE_OFF',
            'Bluetooth is off or permission was denied',
          ),
        );

    final stateSubscription = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected && _connected) {
        _connected = false;
        _lastStatus = _lastStatus.copyWith(connected: false, armed: false);
        _events.add(
          RemoteEvent.socketClosed(
            code: 'BLE_CLOSED',
            message: 'BLE disconnected',
          ),
        );
      }
    });
    _subscriptions.add(stateSubscription);

    await device.connect(timeout: const Duration(seconds: 10));
    _connected = true;

    try {
      await device.requestMtu(247);
    } catch (_) {
      // Some platforms negotiate MTU automatically or reject explicit requests.
    }

    await _discoverProtocolCharacteristics();
    await _subscribeStatus();

    _lastStatus = _lastStatus.copyWith(
      connected: true,
      state: 'BLE_CONNECTED',
      lastAck: 'BLE connected',
    );
    _events.add(RemoteEvent.status(_lastStatus));
  }

  @override
  Future<bool> health() async => _connected;

  @override
  Future<CarStatus> getStatus() async => _lastStatus;

  @override
  Future<CarStatus?> startCar() async {
    _sendJson({
      'type': 'start',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
    return null;
  }

  @override
  Future<void> stopCar() async => sendStop();

  @override
  Future<void> disarmCar() async {
    _sendJson({
      'type': 'disarm',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Future<void> estopCar() async => sendEstop();

  @override
  void sendControl({
    required int vx,
    required int vy,
    required int wz,
    required double speedScale,
  }) {
    _sendJson({
      'type': 'control',
      'seq': _nextSeq(),
      'vx': _clampSpeed(vx),
      'vy': _clampSpeed(vy),
      'wz': _clampSpeed(wz),
      'speedScale': speedScale.clamp(0.1, 1.0),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  void sendStop() {
    _sendJson({
      'type': 'stop',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  void sendEstop() {
    _sendJson({
      'type': 'estop',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  void sendHeartbeat() {
    _sendJson({
      'type': 'heartbeat',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  void disconnect({bool sendStop = true}) {
    if (sendStop && _connected) {
      try {
        this.sendStop();
      } catch (_) {
        // Best effort during lifecycle transitions.
      }
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    unawaited(device.disconnect());
    _connected = false;
    unawaited(_events.close());
  }

  Future<void> _discoverProtocolCharacteristics() async {
    final services = await device.discoverServices();
    for (final service in services) {
      if (service.serviceUuid != serviceUuid) continue;
      for (final characteristic in service.characteristics) {
        if (characteristic.characteristicUuid == rxCharacteristicUuid) {
          _rxCharacteristic = characteristic;
        } else if (characteristic.characteristicUuid == txCharacteristicUuid) {
          _txCharacteristic = characteristic;
        }
      }
    }

    if (_rxCharacteristic == null || _txCharacteristic == null) {
      throw const RemoteApiException(
        'BLE_PROTOCOL_MISSING',
        'AtlasCar-RC BLE RX/TX characteristics were not found',
      );
    }
  }

  Future<void> _subscribeStatus() async {
    final tx = _txCharacteristic;
    if (tx == null) {
      throw const RemoteApiException('BLE_TX_MISSING', 'BLE TX is missing');
    }

    final subscription = tx.onValueReceived.listen(_handleNotification);
    _subscriptions.add(subscription);
    await tx.setNotifyValue(true);
  }

  void _handleNotification(List<int> value) {
    final text = utf8.decode(value, allowMalformed: true);
    _rxBuffer.write(text);
    _drainReceivedFrames();
  }

  void _drainReceivedFrames() {
    var text = _rxBuffer.toString();
    while (text.contains('\n')) {
      final index = text.indexOf('\n');
      final line = text.substring(0, index).trim();
      text = text.substring(index + 1);
      if (line.isNotEmpty) {
        _handleJsonLine(line);
      }
    }

    _rxBuffer
      ..clear()
      ..write(text);

    final pending = _rxBuffer.toString().trim();
    if (pending.startsWith('{') && pending.endsWith('}')) {
      _rxBuffer.clear();
      _handleJsonLine(pending);
    }
  }

  void _handleJsonLine(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map<String, dynamic>) {
        _events.add(RemoteEvent.error('BLE_BAD_FRAME', 'Received non-object BLE frame'));
        return;
      }
      switch (decoded['type']) {
        case 'status':
          _lastStatus = CarStatus.fromJson(decoded).copyWith(connected: true);
          _events.add(RemoteEvent.status(_lastStatus));
          break;
        case 'error':
          _events.add(
            RemoteEvent.error(
              decoded['code']?.toString() ?? 'BLE_REMOTE_ERROR',
              decoded['message']?.toString() ?? 'BLE remote error',
            ),
          );
          break;
        default:
          _events.add(RemoteEvent.raw(decoded));
      }
    } catch (error) {
      _events.add(RemoteEvent.error('BLE_BAD_JSON', error.toString()));
    }
  }

  void _sendJson(Map<String, dynamic> frame) {
    final rx = _rxCharacteristic;
    if (!_connected || rx == null) {
      throw const RemoteApiException('BLE_CLOSED', 'BLE is not connected');
    }
    final data = utf8.encode('${jsonEncode(frame)}\n');
    unawaited(rx.write(data, withoutResponse: true));
  }

  int _nextSeq() {
    final value = _seq;
    _seq = _seq == 0x7fffffff ? 1 : _seq + 1;
    return value;
  }

  int _clampSpeed(int value) {
    return max(-1000, min(1000, value));
  }
}
