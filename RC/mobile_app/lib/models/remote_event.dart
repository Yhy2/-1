import 'car_status.dart';

enum RemoteEventType { status, error, socketClosed, raw }

class RemoteEvent {
  const RemoteEvent._({
    required this.type,
    this.status,
    this.code,
    this.message,
    this.raw,
  });

  final RemoteEventType type;
  final CarStatus? status;
  final String? code;
  final String? message;
  final Map<String, dynamic>? raw;

  factory RemoteEvent.status(CarStatus status) {
    return RemoteEvent._(type: RemoteEventType.status, status: status);
  }

  factory RemoteEvent.error(String code, String message) {
    return RemoteEvent._(
      type: RemoteEventType.error,
      code: code,
      message: message,
    );
  }

  factory RemoteEvent.socketClosed({
    String code = 'SOCKET_CLOSED',
    String message = 'Connection closed',
  }) {
    return RemoteEvent._(
      type: RemoteEventType.socketClosed,
      code: code,
      message: message,
    );
  }

  factory RemoteEvent.raw(Map<String, dynamic> raw) {
    return RemoteEvent._(type: RemoteEventType.raw, raw: raw);
  }
}
