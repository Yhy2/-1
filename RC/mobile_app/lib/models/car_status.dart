class CarStatus {
  const CarStatus({
    this.connected = false,
    this.serialOk = false,
    this.mode = 'UNKNOWN',
    this.armed = false,
    this.failsafe = false,
    this.state = 'DISCONNECTED',
    this.lastCommand = '',
    this.lastAck = '',
    this.lastError = '',
    this.latencyMs,
    this.fl,
    this.fr,
    this.rl,
    this.rr,
  });

  final bool connected;
  final bool serialOk;
  final String mode;
  final bool armed;
  final bool failsafe;
  final String state;
  final String lastCommand;
  final String lastAck;
  final String lastError;
  final int? latencyMs;
  final int? fl;
  final int? fr;
  final int? rl;
  final int? rr;

  factory CarStatus.fromJson(Map<String, dynamic> json) {
    return CarStatus(
      connected: _asBool(json['connected']),
      serialOk: _asBool(json['serialOk']),
      mode: _asString(json['mode'], fallback: 'UNKNOWN'),
      armed: _asBool(json['armed']),
      failsafe: _asBool(json['failsafe']),
      state: _asString(json['state'], fallback: 'UNKNOWN'),
      lastCommand: _asString(json['lastCommand']),
      lastAck: _asString(json['lastAck']),
      lastError: _asString(json['lastError']),
      latencyMs: _asInt(json['latencyMs']),
      fl: _asInt(json['fl']),
      fr: _asInt(json['fr']),
      rl: _asInt(json['rl']),
      rr: _asInt(json['rr']),
    );
  }

  CarStatus copyWith({
    bool? connected,
    bool? serialOk,
    String? mode,
    bool? armed,
    bool? failsafe,
    String? state,
    String? lastCommand,
    String? lastAck,
    String? lastError,
    int? latencyMs,
    int? fl,
    int? fr,
    int? rl,
    int? rr,
  }) {
    return CarStatus(
      connected: connected ?? this.connected,
      serialOk: serialOk ?? this.serialOk,
      mode: mode ?? this.mode,
      armed: armed ?? this.armed,
      failsafe: failsafe ?? this.failsafe,
      state: state ?? this.state,
      lastCommand: lastCommand ?? this.lastCommand,
      lastAck: lastAck ?? this.lastAck,
      lastError: lastError ?? this.lastError,
      latencyMs: latencyMs ?? this.latencyMs,
      fl: fl ?? this.fl,
      fr: fr ?? this.fr,
      rl: rl ?? this.rl,
      rr: rr ?? this.rr,
    );
  }

  static bool _asBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.toLowerCase();
      return normalized == 'true' || normalized == '1' || normalized == 'yes';
    }
    return false;
  }

  static String _asString(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    return value.toString();
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
