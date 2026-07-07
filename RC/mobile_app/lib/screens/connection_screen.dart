import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ble_remote_transport.dart';
import '../services/remote_api.dart';
import '../services/remote_transport.dart';
import '../services/wifi_remote_transport.dart';
import 'control_screen.dart';

enum _ConnectionMode { wifi, ble }

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  final TextEditingController _hostController =
      TextEditingController(text: '192.168.1.50');
  final TextEditingController _portController =
      TextEditingController(text: '8080');

  _ConnectionMode _mode = _ConnectionMode.wifi;
  bool _checking = false;
  bool _scanning = false;
  String _message = 'Select Wi-Fi or BLE, then connect to Atlas.';
  List<ScanResult> _bleResults = const [];
  ScanResult? _selectedBleResult;

  @override
  void initState() {
    super.initState();
    _loadSavedConfig();
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString('atlas_host');
    final port = prefs.getInt('atlas_port');
    final mode = prefs.getString('transport_mode');
    if (!mounted) return;
    if (host != null && host.isNotEmpty) {
      _hostController.text = host;
    }
    if (port != null) {
      _portController.text = port.toString();
    }
    if (mode == 'ble') {
      setState(() => _mode = _ConnectionMode.ble);
    }
  }

  Future<void> _saveWifiConfig(String host, int port) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('atlas_host', host);
    await prefs.setInt('atlas_port', port);
    await prefs.setString('transport_mode', 'wifi');
  }

  Future<void> _saveBleConfig(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_ble_name', name);
    await prefs.setString('transport_mode', 'ble');
  }

  Future<void> _testWifiConnection() async {
    final config = _readWifiConfig();
    if (config == null) return;

    setState(() {
      _checking = true;
      _message = 'Testing Atlas HTTP health...';
    });

    final api = RemoteApi(host: config.host, port: config.port);
    try {
      final ok = await api.health();
      if (!mounted) return;
      setState(() {
        _message = ok ? 'Atlas HTTP service is online.' : 'Atlas health returned false.';
      });
      if (ok) {
        await _saveWifiConfig(config.host, config.port);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = 'Wi-Fi test failed: $error');
    } finally {
      api.disconnect(sendStop: false);
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _scanBle() async {
    setState(() {
      _scanning = true;
      _message = 'Scanning for AtlasCar-RC...';
      _bleResults = const [];
      _selectedBleResult = null;
    });

    StreamSubscription<List<ScanResult>>? subscription;
    try {
      final isSupported = await FlutterBluePlus.isSupported;
      if (!isSupported) {
        throw const RemoteApiException('BLE_UNSUPPORTED', 'BLE is not supported.');
      }
      await FlutterBluePlus.adapterState
          .where((state) => state == BluetoothAdapterState.on)
          .first
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw const RemoteApiException(
              'BLE_OFF',
              'Bluetooth is off or permission was denied.',
            ),
          );

      subscription = FlutterBluePlus.scanResults.listen((results) {
        final atlasResults = results.where(_isAtlasResult).toList();
        if (!mounted) return;
        setState(() {
          _bleResults = atlasResults;
          _selectedBleResult ??=
              atlasResults.isNotEmpty ? atlasResults.first : null;
        });
      });

      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 6));
      await Future<void>.delayed(const Duration(seconds: 6));
      if (!mounted) return;
      setState(() {
        _message = _bleResults.isEmpty
            ? 'No AtlasCar-RC BLE device found.'
            : 'Select a BLE device, then enter remote control.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _message = 'BLE scan failed: $error');
    } finally {
      await FlutterBluePlus.stopScan();
      await subscription?.cancel();
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  Future<void> _enterControl() async {
    final transport = await _buildTransport();
    if (transport == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ControlScreen(transport: transport),
      ),
    );
  }

  Future<RemoteTransport?> _buildTransport() async {
    if (_mode == _ConnectionMode.wifi) {
      final config = _readWifiConfig();
      if (config == null) return null;
      await _saveWifiConfig(config.host, config.port);
      return WifiRemoteTransport(host: config.host, port: config.port);
    }

    final result = _selectedBleResult;
    if (result == null) {
      setState(() => _message = 'Scan and select AtlasCar-RC first.');
      return null;
    }

    final name = _scanResultName(result);
    await _saveBleConfig(name);
    return BleRemoteTransport(device: result.device, name: name);
  }

  _AtlasConfig? _readWifiConfig() {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim());
    if (host.isEmpty || port == null || port <= 0 || port > 65535) {
      setState(() => _message = 'Enter a valid Atlas IP and port.');
      return null;
    }
    return _AtlasConfig(host, port);
  }

  bool _isAtlasResult(ScanResult result) {
    final name = _scanResultName(result);
    return name == 'AtlasCar-RC' || name.contains('AtlasCar');
  }

  String _scanResultName(ScanResult result) {
    final advName = result.advertisementData.advName;
    return advName.isNotEmpty ? advName : result.device.remoteId.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Atlas Car Remote')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Connect to Atlas',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<_ConnectionMode>(
                    segments: const [
                      ButtonSegment(
                        value: _ConnectionMode.wifi,
                        icon: Icon(Icons.wifi),
                        label: Text('Wi-Fi'),
                      ),
                      ButtonSegment(
                        value: _ConnectionMode.ble,
                        icon: Icon(Icons.bluetooth),
                        label: Text('BLE'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (selection) {
                      setState(() {
                        _mode = selection.first;
                        _message = _mode == _ConnectionMode.wifi
                            ? 'Enter the Atlas HTTP/WebSocket address.'
                            : 'Scan for AtlasCar-RC over BLE.';
                      });
                    },
                  ),
                  const SizedBox(height: 20),
                  if (_mode == _ConnectionMode.wifi) _wifiPanel(),
                  if (_mode == _ConnectionMode.ble) _blePanel(),
                  const SizedBox(height: 12),
                  Text(_message),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: (_checking || _scanning) ? null : _enterControl,
                    icon: const Icon(Icons.sports_esports),
                    label: const Text('Enter Remote Control'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wifiPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _hostController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Atlas IP',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _portController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Port',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _checking ? null : _testWifiConnection,
          icon: const Icon(Icons.health_and_safety),
          label: Text(_checking ? 'Testing...' : 'Test HTTP Health'),
        ),
      ],
    );
  }

  Widget _blePanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _scanning ? null : _scanBle,
          icon: const Icon(Icons.bluetooth_searching),
          label: Text(_scanning ? 'Scanning...' : 'Scan AtlasCar-RC'),
        ),
        const SizedBox(height: 12),
        if (_bleResults.isEmpty)
          const Text('No BLE devices selected.')
        else
          ..._bleResults.map(
            (result) => RadioListTile<ScanResult>(
              value: result,
              groupValue: _selectedBleResult,
              onChanged: (value) => setState(() => _selectedBleResult = value),
              title: Text(_scanResultName(result)),
              subtitle: Text(result.device.remoteId.toString()),
            ),
          ),
      ],
    );
  }
}

class _AtlasConfig {
  const _AtlasConfig(this.host, this.port);

  final String host;
  final int port;
}
