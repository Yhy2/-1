import 'dart:math';

import 'package:flutter/material.dart';

class ControlJoystick extends StatefulWidget {
  const ControlJoystick({
    super.key,
    required this.label,
    required this.enabled,
    required this.onChanged,
    required this.onReleased,
    required this.resetToken,
    this.rotationOnly = false,
  });

  final String label;
  final bool enabled;
  final bool rotationOnly;
  final int resetToken;
  final ValueChanged<Offset> onChanged;
  final VoidCallback onReleased;

  @override
  State<ControlJoystick> createState() => _ControlJoystickState();
}

class _ControlJoystickState extends State<ControlJoystick> {
  Offset _axis = Offset.zero;

  @override
  void didUpdateWidget(covariant ControlJoystick oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetToken != widget.resetToken || !widget.enabled) {
      _axis = Offset.zero;
    }
  }

  void _update(Offset localPosition, Size size) {
    if (!widget.enabled) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2;
    var delta = localPosition - center;
    if (widget.rotationOnly) {
      delta = Offset(delta.dx, 0);
    }
    if (delta.distance > radius) {
      delta = Offset.fromDirection(delta.direction, radius);
    }

    final axis = Offset(
      (delta.dx / radius).clamp(-1.0, 1.0),
      (-delta.dy / radius).clamp(-1.0, 1.0),
    );

    setState(() => _axis = axis);
    widget.onChanged(axis);
  }

  void _release() {
    if (!widget.enabled) return;
    setState(() => _axis = Offset.zero);
    widget.onChanged(Offset.zero);
    widget.onReleased();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = min(constraints.maxWidth, constraints.maxHeight);
        final knobSize = size * 0.28;
        final knobOffset = Offset(
          _axis.dx * (size - knobSize) / 2,
          -_axis.dy * (size - knobSize) / 2,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: GestureDetector(
                onPanStart: (details) => _update(details.localPosition, Size(size, size)),
                onPanUpdate: (details) => _update(details.localPosition, Size(size, size)),
                onPanEnd: (_) => _release(),
                onPanCancel: _release,
                child: CustomPaint(
                  painter: _JoystickPainter(
                    enabled: widget.enabled,
                    rotationOnly: widget.rotationOnly,
                  ),
                  child: Center(
                    child: Transform.translate(
                      offset: knobOffset,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 80),
                        width: knobSize,
                        height: knobSize,
                        decoration: BoxDecoration(
                          color: widget.enabled
                              ? const Color(0xFF1565C0)
                              : const Color(0xFF9E9E9E),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.18),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              widget.label,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        );
      },
    );
  }
}

class _JoystickPainter extends CustomPainter {
  const _JoystickPainter({
    required this.enabled,
    required this.rotationOnly,
  });

  final bool enabled;
  final bool rotationOnly;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2;

    final basePaint = Paint()
      ..color = enabled ? const Color(0xFFE3F2FD) : const Color(0xFFE0E0E0)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = enabled ? const Color(0xFF90CAF9) : const Color(0xFFBDBDBD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final guidePaint = Paint()
      ..color = enabled ? const Color(0xFF64B5F6) : const Color(0xFFBDBDBD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    canvas.drawCircle(center, radius - 2, basePaint);
    canvas.drawCircle(center, radius - 2, borderPaint);
    canvas.drawLine(Offset(8, center.dy), Offset(size.width - 8, center.dy), guidePaint);
    if (!rotationOnly) {
      canvas.drawLine(Offset(center.dx, 8), Offset(center.dx, size.height - 8), guidePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _JoystickPainter oldDelegate) {
    return oldDelegate.enabled != enabled ||
        oldDelegate.rotationOnly != rotationOnly;
  }
}
