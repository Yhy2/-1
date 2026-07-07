# Development Progress

## Current Target

Build a phone remote-control app that can talk to the Atlas 200I DK A2 gateway
over Wi-Fi or BLE. The phone app must not connect directly to STM32. Atlas stays
responsible for converting app frames into the existing STM32 serial commands.

## Completed In `RC/mobile_app`

- Flutter source skeleton under `RC/mobile_app`.
- Wi-Fi transport:
  - `GET /api/health`
  - `GET /api/car/status`
  - `POST /api/car/start`
  - `POST /api/car/stop`
  - `POST /api/car/disarm`
  - `POST /api/car/estop`
  - WebSocket `/ws/control`
- BLE transport:
  - Scans for `AtlasCar-RC`
  - Connects to the Atlas BLE GATT service
  - Finds RX/TX characteristics
  - Writes newline-delimited JSON frames to RX
  - Parses newline-delimited TX notify status/error frames
- Shared `RemoteTransport` interface used by both Wi-Fi and BLE.
- Connection screen with Wi-Fi/BLE mode selector.
- Control screen shared by both transports:
  - Left joystick maps to `vx/vy`
  - Right joystick maps to `wz`
  - Low/mid/high speed scale
  - 50 ms control loop
  - Idle heartbeat
  - Start, stop, disarm, emergency stop
  - Stop on joystick release
  - Stop on app background/inactive/detached lifecycle
  - Status and debug display
- README updated with current Wi-Fi/BLE behavior and Android permission notes.

## Important Local Limitation

This Windows machine currently has no `flutter` or `dart` executable on `PATH`.
Because of that, the app has not been validated with:

```bash
flutter create .
flutter pub get
flutter analyze
flutter run
```

Run those commands after installing Flutter. If `flutter create .` generates the
Android project, confirm the Android manifest contains network and BLE
permissions listed in `RC/mobile_app/README.md`.

## Next Recommended Work

1. Install Flutter and run `flutter create .` inside `RC/mobile_app`.
2. Run `flutter pub get` and `flutter analyze`; fix any package API mismatch.
3. Create the Atlas-side `RC/atlas_server` service:
   - FastAPI HTTP/WebSocket
   - serial bridge to STM32
   - controller state machine
   - BLE GATT server
   - Wi-Fi/BLE single-controller arbitration
4. Test Wi-Fi first against a mocked Atlas server or the real Atlas service.
5. Test BLE with a BLE debug app before moving the car wheels.
