import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/car_status.dart';
import '../models/remote_event.dart';

class RemoteApi {
  RemoteApi({
    required this.host,
    required this.port,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final String host;
  final int port;
  final http.Client _httpClient;

  final StreamController<RemoteEvent> _events =
      StreamController<RemoteEvent>.broadcast();

  WebSocketChannel? _channel;
  int _seq = 1;
  bool _socketConnected = false;

  Stream<RemoteEvent> get events => _events.stream;
  bool get isSocketConnected => _socketConnected;

  Uri get _httpBase => Uri.parse('http://$host:$port');
  Uri get _wsUri => Uri.parse('ws://$host:$port/ws/control');

  Future<bool> health() async {
    final response = await _httpClient
        .get(_httpBase.replace(path: '/api/health'))
        .timeout(const Duration(seconds: 3));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return false;
    }
    final body = jsonDecode(response.body);
    return body is Map<String, dynamic> && body['ok'] == true;
  }

  Future<CarStatus> getStatus() async {
    final response = await _get('/api/car/status');
    return CarStatus.fromJson(response);
  }

  Future<CarStatus?> startCar() async {
    final response = await _post('/api/car/start');
    if (response.isEmpty) return null;
    return CarStatus.fromJson(response);
  }

  Future<void> stopCar() async {
    await _post('/api/car/stop');
  }

  Future<void> disarmCar() async {
    await _post('/api/car/disarm');
  }

  Future<void> estopCar() async {
    await _post('/api/car/estop');
  }

  void connectWebSocket() {
    disconnect(sendStop: false, closeHttp: false);
    _channel = WebSocketChannel.connect(_wsUri);
    _socketConnected = true;

    _channel!.stream.listen(
      _handleSocketMessage,
      onError: (Object error) {
        _socketConnected = false;
        _events.add(RemoteEvent.error('SOCKET_ERROR', error.toString()));
      },
      onDone: () {
        _socketConnected = false;
        _events.add(
          RemoteEvent.socketClosed(
            code: 'SOCKET_CLOSED',
            message: 'WebSocket disconnected',
          ),
        );
      },
      cancelOnError: false,
    );
  }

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

  void sendStop() {
    _sendJson({
      'type': 'stop',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void sendEstop() {
    _sendJson({
      'type': 'estop',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void sendHeartbeat() {
    _sendJson({
      'type': 'heartbeat',
      'seq': _nextSeq(),
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void disconnect({bool sendStop = true, bool closeHttp = true}) {
    if (sendStop && _socketConnected) {
      sendStopFrameSafely();
    }
    _channel?.sink.close();
    _channel = null;
    _socketConnected = false;
    if (closeHttp) {
      _httpClient.close();
      unawaited(_events.close());
    }
  }

  void sendStopFrameSafely() {
    try {
      sendStop();
    } catch (_) {
      // Best effort during lifecycle transitions.
    }
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final response = await _httpClient
        .get(_httpBase.replace(path: path))
        .timeout(const Duration(seconds: 4));
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _post(String path) async {
    final response = await _httpClient
        .post(_httpBase.replace(path: path))
        .timeout(const Duration(seconds: 4));
    return _decodeResponse(response);
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RemoteApiException(
        'HTTP_${response.statusCode}',
        response.body.isEmpty ? 'Request failed' : response.body,
      );
    }
    if (response.body.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    return <String, dynamic>{'data': decoded};
  }

  void _handleSocketMessage(dynamic message) {
    try {
      final decoded = jsonDecode(message.toString());
      if (decoded is! Map<String, dynamic>) {
        _events.add(RemoteEvent.error('BAD_FRAME', 'Received non-object frame'));
        return;
      }

      switch (decoded['type']) {
        case 'status':
          _events.add(RemoteEvent.status(CarStatus.fromJson(decoded)));
          break;
        case 'error':
          _events.add(
            RemoteEvent.error(
              decoded['code']?.toString() ?? 'REMOTE_ERROR',
              decoded['message']?.toString() ?? 'Atlas returned an error',
            ),
          );
          break;
        default:
          _events.add(RemoteEvent.raw(decoded));
      }
    } catch (error) {
      _events.add(RemoteEvent.error('BAD_JSON', error.toString()));
    }
  }

  void _sendJson(Map<String, dynamic> frame) {
    final channel = _channel;
    if (channel == null || !_socketConnected) {
      throw const RemoteApiException('SOCKET_CLOSED', 'WebSocket is not connected');
    }
    channel.sink.add(jsonEncode(frame));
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

class RemoteApiException implements Exception {
  const RemoteApiException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}
