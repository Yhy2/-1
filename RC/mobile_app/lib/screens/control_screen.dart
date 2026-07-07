import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/car_status.dart';
import '../models/remote_event.dart';
import '../services/remote_transport.dart';
import '../widgets/control_joystick.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({
    super.key,
    required this.transport,
  });

  final RemoteTransport transport;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen>
    with WidgetsBindingObserver {
  StreamSubscription<RemoteEvent>? _eventSubscription;
  Timer? _controlTimer;

  CarStatus _status = const CarStatus();
  Offset _moveAxis = Offset.zero;
  Offset _turnAxis = Offset.zero;
  double _speedScale = 0.3;
  bool _connecting = true;
  bool _starting = false;
  bool _estopped = false;
  String _appState = 'CONNECTING';
  String _lastSent = '';
  String _lastError = '';
  int _joystickResetToken = 0;
  DateTime _lastHeartbeat = DateTime.fromMillisecondsSinceEpoch(0);

  RemoteTransport get _transport => widget.transport;
  bool get _transportConnected => _transport.isConnected;
  bool get _canDrive =>
      _transportConnected &&
      _status.armed &&
      !_status.failsafe &&
      !_estopped &&
      _status.serialOk;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSpeedScale();
    _connectTransport();
    _startControlTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sendStopBestEffort();
    _controlTimer?.cancel();
    _eventSubscription?.cancel();
    _transport.disconnect();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _resetJoystickTargets();
      _sendStopBestEffort();
      if (mounted) {
        setState(() => _appState = 'STOPPED');
      }
    }
  }

  Future<void> _loadSpeedScale() async {
    final prefs = await SharedPreferences.getInstance();
    final scale = prefs.getDouble('speed_scale') ?? 0.3;
    if (mounted) {
      setState(() => _speedScale = _normalizeSpeedScale(scale));
    }
  }

  Future<void> _saveSpeedScale(double scale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('speed_scale', scale);
  }

  Future<void> _connectTransport() async {
    setState(() {
      _connecting = true;
      _appState = 'CONNECTING';
      _lastError = '';
    });

    try {
      await _eventSubscription?.cancel();
      _eventSubscription = _transport.events.listen(_handleRemoteEvent);
      await _transport.connect();
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _appState = _transport.label == 'BLE' ? 'BLE_CONNECTED' : 'CONNECTED';
        _status = _status.copyWith(connected: true);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _appState = 'ERROR';
        _lastError = 'Connect failed: $error';
        _resetJoystickTargets();
      });
    }
  }

  void _handleRemoteEvent(RemoteEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case RemoteEventType.status:
        final status = event.status!;
        setState(() {
          _status = status.copyWith(connected: _transportConnected);
          _appState = _deriveAppState(status);
          _lastError = status.lastError.isNotEmpty ? status.lastError : _lastError;
          if (status.failsafe) {
            _resetJoystickTargets();
          }
        });
        break;
      case RemoteEventType.error:
        setState(() {
          _lastError = _friendlyError(event.code, event.message);
          if (_isSevereError(event.code)) {
            _resetJoystickTargets();
            _appState = 'ERROR';
          }
        });
        break;
      case RemoteEventType.socketClosed:
        setState(() {
          _appState = 'DISCONNECTED';
          _lastError = event.message ?? 'Connection closed';
          _status = _status.copyWith(connected: false, armed: false);
          _resetJoystickTargets();
        });
        break;
      case RemoteEventType.raw:
        break;
    }
  }

  String _deriveAppState(CarStatus status) {
    if (!_transportConnected) return 'DISCONNECTED';
    if (_estopped) return 'ESTOP';
    if (status.failsafe) return 'ERROR';
    if (status.armed && (_moveAxis != Offset.zero || _turnAxis != Offset.zero)) {
      return 'RUNNING';
    }
    if (status.armed) return 'ARMED';
    return _transport.label == 'BLE' ? 'BLE_CONNECTED' : 'CONNECTED';
  }

  void _startControlTimer() {
    _controlTimer?.cancel();
    _controlTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!_transportConnected) return;

      if (_canDrive && (_moveAxis != Offset.zero || _turnAxis != Offset.zero)) {
        final vx = _axisToSpeed(_moveAxis.dy);
        final vy = _axisToSpeed(_moveAxis.dx);
        final wz = _axisToSpeed(_turnAxis.dx);
        try {
          _transport.sendControl(
            vx: vx,
            vy: vy,
            wz: wz,
            speedScale: _speedScale,
          );
          setState(() {
            _lastSent = 'control vx=$vx vy=$vy wz=$wz';
            _appState = 'RUNNING';
          });
        } catch (error) {
          setState(() => _lastError = error.toString());
        }
        return;
      }

      final now = DateTime.now();
      if (now.difference(_lastHeartbeat).inMilliseconds >= 200) {
        try {
          _transport.sendHeartbeat();
          _lastHeartbeat = now;
          setState(() => _lastSent = 'heartbeat');
        } catch (_) {
          // Connection errors are reported by the transport event stream.
        }
      }
    });
  }

  int _axisToSpeed(double axis) {
    final normalized = axis.abs() < 0.08 ? 0.0 : axis;
    final value = normalized * 1000 * _speedScale;
    final rounded = value.round();
    if (rounded.abs() < 80) return 0;
    return max(-1000, min(1000, rounded));
  }

  Future<void> _startCar() async {
    setState(() {
      _starting = true;
      _lastError = '';
      _appState = 'STARTING';
    });

    try {
      if (!_transportConnected) {
        await _connectTransport();
      }
      final status = await _transport.startCar();
      if (!mounted) return;
      setState(() {
        _estopped = false;
        if (status != null) {
          _status = status.copyWith(connected: _transportConnected);
        } else {
          _status = _status.copyWith(
            connected: _transportConnected,
            armed: true,
            failsafe: false,
            mode: 'RC',
            serialOk: true,
          );
        }
        _appState = 'ARMED';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _appState = 'ERROR';
        _lastError = 'Start failed: $error';
      });
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  Future<void> _stopCar() async {
    _resetJoystickTargets();
    _sendStopBestEffort();
    try {
      await _transport.stopCar();
    } catch (error) {
      if (mounted) setState(() => _lastError = 'Stop failed: $error');
    }
    if (mounted) setState(() => _appState = 'STOPPED');
  }

  Future<void> _disarmCar() async {
    _resetJoystickTargets();
    _sendStopBestEffort();
    try {
      await _transport.disarmCar();
      if (!mounted) return;
      setState(() {
        _status = _status.copyWith(armed: false);
        _appState = _transport.label == 'BLE' ? 'BLE_CONNECTED' : 'CONNECTED';
      });
    } catch (error) {
      if (mounted) setState(() => _lastError = 'Disarm failed: $error');
    }
  }

  Future<void> _estopCar() async {
    _resetJoystickTargets();
    try {
      if (_transportConnected) _transport.sendEstop();
      await _transport.estopCar();
    } catch (error) {
      if (mounted) setState(() => _lastError = 'Estop failed: $error');
    }
    if (mounted) {
      setState(() {
        _estopped = true;
        _status = _status.copyWith(armed: false, mode: 'SAFE');
        _appState = 'ESTOP';
        _lastSent = 'estop';
      });
    }
  }

  void _sendStopBestEffort() {
    if (_transportConnected) {
      try {
        _transport.sendStop();
        _lastSent = 'stop';
      } catch (_) {
        // Best effort only.
      }
    }
  }

  void _resetJoystickTargets() {
    _moveAxis = Offset.zero;
    _turnAxis = Offset.zero;
    _joystickResetToken++;
  }

  void _setSpeedScale(double scale) {
    setState(() => _speedScale = scale);
    unawaited(_saveSpeedScale(scale));
  }

  double _normalizeSpeedScale(double scale) {
    if (scale <= 0.45) return 0.3;
    if (scale <= 0.8) return 0.6;
    return 1.0;
  }

  String _friendlyError(String? code, String? message) {
    final raw = message ?? 'Unknown error';
    switch (code) {
      case 'SERIAL_LOCKED':
        return 'Car is locked. Tap Start Remote Control again. Raw: $raw';
      case 'FAILSAFE':
      case 'ERR_FAILSAFE':
        return 'STM32 failsafe is active. Confirm safety and start again. Raw: $raw';
      case 'ESTOP':
        return 'Emergency stop is active. Start again before driving. Raw: $raw';
      case 'SOCKET_CLOSED':
      case 'SOCKET_ERROR':
      case 'BLE_CLOSED':
        return 'Transport disconnected. Reconnect before driving. Raw: $raw';
      case 'CONTROL_BUSY':
        return 'Another transport currently owns control. Raw: $raw';
      default:
        return raw;
    }
  }

  bool _isSevereError(String? code) {
    return code == 'SERIAL_LOCKED' ||
        code == 'FAILSAFE' ||
        code == 'ERR_FAILSAFE' ||
        code == 'ESTOP' ||
        code == 'SOCKET_CLOSED' ||
        code == 'SOCKET_ERROR' ||
        code == 'BLE_CLOSED';
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 760;

    return PopScope(
      canPop: true,
      onPopInvoked: (_) => _sendStopBestEffort(),
      child: Scaffold(
        appBar: AppBar(
          title: Text('${_transport.label} ${_transport.displayName}'),
          actions: [
            IconButton(
              tooltip: 'Reconnect',
              onPressed: _connecting ? null : _connectTransport,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              _StatusBar(
                appState: _appState,
                status: _status.copyWith(connected: _transportConnected),
                speedScale: _speedScale,
                transport: _transport.label,
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_connecting)
                            const LinearProgressIndicator(minHeight: 3),
                          if (_connecting) const SizedBox(height: 14),
                          isWide
                              ? Row(
                                  children: [
                                    Expanded(child: _movementJoystick()),
                                    const SizedBox(width: 28),
                                    Expanded(child: _rotationJoystick()),
                                  ],
                                )
                              : Column(
                                  children: [
                                    _movementJoystick(),
                                    const SizedBox(height: 24),
                                    _rotationJoystick(),
                                  ],
                                ),
                          const SizedBox(height: 18),
                          _SpeedSelector(
                            value: _speedScale,
                            onChanged: _setSpeedScale,
                          ),
                          const SizedBox(height: 14),
                          _ActionPanel(
                            canStart: !_starting && !_connecting,
                            canStop: _transportConnected,
                            starting: _starting,
                            onStart: _startCar,
                            onStop: _stopCar,
                            onDisarm: _disarmCar,
                            onEstop: _estopCar,
                          ),
                          const SizedBox(height: 14),
                          _DebugPanel(
                            lastSent: _lastSent,
                            lastAck: _status.lastAck,
                            lastError: _lastError.isNotEmpty
                                ? _lastError
                                : _status.lastError,
                            vx: _axisToSpeed(_moveAxis.dy),
                            vy: _axisToSpeed(_moveAxis.dx),
                            wz: _axisToSpeed(_turnAxis.dx),
                            transport: _transport.label,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _movementJoystick() {
    return SizedBox(
      height: 280,
      child: ControlJoystick(
        label: 'Forward / Strafe',
        enabled: _canDrive,
        resetToken: _joystickResetToken,
        onChanged: (axis) => setState(() => _moveAxis = axis),
        onReleased: _sendStopBestEffort,
      ),
    );
  }

  Widget _rotationJoystick() {
    return SizedBox(
      height: 280,
      child: ControlJoystick(
        label: 'Rotate',
        enabled: _canDrive,
        rotationOnly: true,
        resetToken: _joystickResetToken,
        onChanged: (axis) => setState(() => _turnAxis = axis),
        onReleased: _sendStopBestEffort,
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.appState,
    required this.status,
    required this.speedScale,
    required this.transport,
  });

  final String appState;
  final CarStatus status;
  final double speedScale;
  final String transport;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _StatusChip(label: 'App', value: appState, ok: appState != 'ERROR'),
          _StatusChip(label: 'Link', value: transport, ok: status.connected),
          _StatusChip(
            label: 'Atlas',
            value: status.connected ? 'connected' : 'offline',
            ok: status.connected,
          ),
          _StatusChip(
            label: 'Serial',
            value: status.serialOk ? 'ok' : 'bad',
            ok: status.serialOk,
          ),
          _StatusChip(label: 'Mode', value: status.mode, ok: status.mode == 'RC'),
          _StatusChip(
            label: 'Armed',
            value: status.armed ? 'yes' : 'no',
            ok: status.armed,
          ),
          _StatusChip(
            label: 'Failsafe',
            value: status.failsafe ? 'active' : 'normal',
            ok: !status.failsafe,
          ),
          _StatusChip(
            label: 'Speed',
            value: '${(speedScale * 100).round()}%',
            ok: true,
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.value,
    required this.ok,
  });

  final String label;
  final String value;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final color = ok ? const Color(0xFF2E7D32) : const Color(0xFFC62828);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        border: Border.all(color: color.withOpacity(0.35)),
        borderRadius: BorderRadius.circular(8),
        color: color.withOpacity(0.08),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _SpeedSelector extends StatelessWidget {
  const _SpeedSelector({
    required this.value,
    required this.onChanged,
  });

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<double>(
      segments: const [
        ButtonSegment(value: 0.3, label: Text('Low 30%')),
        ButtonSegment(value: 0.6, label: Text('Mid 60%')),
        ButtonSegment(value: 1.0, label: Text('High 100%')),
      ],
      selected: {value},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }
}

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({
    required this.canStart,
    required this.canStop,
    required this.starting,
    required this.onStart,
    required this.onStop,
    required this.onDisarm,
    required this.onEstop,
  });

  final bool canStart;
  final bool canStop;
  final bool starting;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onDisarm;
  final VoidCallback onEstop;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      alignment: WrapAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: canStart ? onStart : null,
          icon: const Icon(Icons.play_arrow),
          label: Text(starting ? 'Starting...' : 'Start Remote Control'),
        ),
        OutlinedButton.icon(
          onPressed: canStop ? onStop : null,
          icon: const Icon(Icons.stop),
          label: const Text('Stop'),
        ),
        OutlinedButton.icon(
          onPressed: canStop ? onDisarm : null,
          icon: const Icon(Icons.lock),
          label: const Text('Disarm'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFC62828),
            foregroundColor: Colors.white,
          ),
          onPressed: onEstop,
          icon: const Icon(Icons.warning),
          label: const Text('E-Stop'),
        ),
      ],
    );
  }
}

class _DebugPanel extends StatelessWidget {
  const _DebugPanel({
    required this.lastSent,
    required this.lastAck,
    required this.lastError,
    required this.vx,
    required this.vy,
    required this.wz,
    required this.transport,
  });

  final String lastSent;
  final String lastAck;
  final String lastError;
  final int vx;
  final int vy;
  final int wz;
  final String transport;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE0E0E0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Debug',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 8),
          Text('Transport: $transport'),
          Text('Current speed: vx=$vx vy=$vy wz=$wz'),
          Text('Last sent: ${lastSent.isEmpty ? '-' : lastSent}'),
          Text('Last ACK: ${lastAck.isEmpty ? '-' : lastAck}'),
          Text(
            'Last error: ${lastError.isEmpty ? '-' : lastError}',
            style: TextStyle(
              color: lastError.isEmpty ? null : const Color(0xFFC62828),
            ),
          ),
        ],
      ),
    );
  }
}
