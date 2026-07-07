# Atlas Car Remote App

Flutter source for the mobile controller used by the Atlas 200I DK A2 gateway.
The app talks only to Atlas, never directly to the STM32 firmware.

## Implemented

- Wi-Fi mode using HTTP health/status/actions and WebSocket control frames.
- BLE mode scanning for `AtlasCar-RC`.
- BLE GATT connection using Nordic UART style UUIDs:
  - Service: `6e400001-b5a3-f393-e0a9-e50e24dcca9e`
  - RX write: `6e400002-b5a3-f393-e0a9-e50e24dcca9e`
  - TX notify: `6e400003-b5a3-f393-e0a9-e50e24dcca9e`
- Shared `RemoteTransport` interface for Wi-Fi and BLE.
- Start, stop, disarm, emergency stop, heartbeat, and `control` frames.
- Dual joystick control: `vx/vy` on the left, `wz` on the right.
- Low, mid, and high speed scales: `0.3`, `0.6`, `1.0`.
- 50 ms control loop and 200 ms idle heartbeat.
- Stop-on-release and stop-on-background lifecycle protection.
- Status/debug display for connection, serial, mode, armed, failsafe, ACK, and errors.

## Local Environment

This Windows machine currently has no Flutter SDK or Dart SDK on `PATH`, so
`flutter create .`, `flutter analyze`, `flutter run`, and APK packaging were not
run here.

After installing Flutter:

```bash
cd C:\Users\lenovo\Desktop\Led_Test\RC\mobile_app
flutter create .
flutter pub get
flutter analyze
flutter run
```

## Android Notes

After `flutter create .`, confirm Android permissions in
`android/app/src/main/AndroidManifest.xml`.

Wi-Fi:

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

If debugging cleartext HTTP on Android 9+:

```xml
android:usesCleartextTraffic="true"
```

BLE on Android 12+:

```xml
<uses-permission android:name="android.permission.BLUETOOTH_SCAN" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
```

BLE on Android 11 and below may also need:

```xml
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
```

## Atlas Interfaces

Wi-Fi HTTP:

```text
http://<atlas_ip>:8080
```

Wi-Fi WebSocket:

```text
ws://<atlas_ip>:8080/ws/control
```

BLE device name:

```text
AtlasCar-RC
```

Control frame:

```json
{"type":"control","seq":1,"vx":300,"vy":0,"wz":-80,"speedScale":0.3,"ts":1720000000000}
```

Stop frame:

```json
{"type":"stop","seq":2}
```

Emergency stop frame:

```json
{"type":"estop","seq":3}
```

## Safety Behavior

- Joysticks are disabled when disconnected, not armed, failsafe, serial bad, or estopped.
- Joystick release immediately sends `stop`.
- App lifecycle `inactive`, `paused`, or `detached` sends `stop`.
- Reconnect never resumes movement automatically; the user must start remote control again.
