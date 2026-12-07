import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin_code_fields/pin_code_fields.dart';

import '../../core/theme/app_colors.dart';

/// 6-digit OTP entry, a Verify button and a 30s resend timer (spec's "OTP
/// Verification" screen). Purely a text-entry widget — it reports what was
/// typed via [onCompleted] when Verify is tapped (2026-12-07: never on its
/// own as the sixth digit lands) and lets the caller verify it (against
/// Firebase Auth's real SMS code).
/// [onResend] fires when the user taps "Resend code", in addition to this
/// widget restarting its own countdown — the caller is responsible for
/// actually re-triggering delivery of a new code.
class OtpInputField extends StatefulWidget {
  const OtpInputField({
    super.key,
    required this.onCompleted,
    this.onResend,
    this.length = 6,
    this.busy = false,
  });

  /// Called with the typed code when Verify is tapped.
  final ValueChanged<String> onCompleted;

  /// The caller is checking a code: Verify is disabled meanwhile.
  final bool busy;
  final VoidCallback? onResend;
  final int length;

  @override
  State<OtpInputField> createState() => _OtpInputFieldState();
}

class _OtpInputFieldState extends State<OtpInputField> {
  final _controller = TextEditingController();
  Timer? _timer;
  String _code = '';
  int _secondsLeft = 30;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _secondsLeft = 30;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_secondsLeft <= 1) {
        t.cancel();
        setState(() => _secondsLeft = 0);
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    return Column(
      children: [
        PinCodeTextField(
          appContext: context,
          length: widget.length,
          controller: _controller,
          // Centered with explicit per-box padding below (rather than
          // relying on the package's own default spaceBetween, which
          // spreads/shrinks the gaps based on however wide the parent
          // happens to be) so the 6 boxes always sit with a consistent,
          // visible gap instead of reading as one solid touching strip.
          // Centred in the card (2026-11-18; was `start`, which left the
          // boxes hugging the left edge).
          mainAxisAlignment: MainAxisAlignment.center,
          // Explicit, not relying on the package's own (nominally
          // transparent) default — this is the strip behind the boxes:
          // pin_code_fields paints its whole outer row, gaps included, in
          // this color.
          backgroundColor: Colors.transparent,
          // _controller is owned and disposed by this State (see dispose()
          // below) — pin_code_fields defaults to disposing it too, which
          // double-disposes and throws "used after being disposed" during
          // teardown (e.g. right after OTP completes and the screen navigates
          // away).
          autoDisposeControllers: false,
          // Default true — hints the hidden text field underneath the
          // boxes as a one-time-code field, which is what was actually
          // behind the "white strip": Android's own SMS/OTP autofill
          // suggestion bar, drawn by the OS over the field, not by
          // anything in pinTheme below. Long-press-to-paste (built into
          // the package) still covers pasting a code manually.
          enablePinAutofill: false,
          keyboardType: TextInputType.number,
          animationType: AnimationType.fade,
          onChanged: (value) => setState(() => _code = value),
          // No automatic check when the sixth digit lands (2026-12-07): the
          // person taps Verify below.
          pinTheme: PinTheme(
            shape: PinCodeFieldShape.box,
            borderRadius: BorderRadius.circular(8),
            fieldHeight: 45,
            fieldWidth: 40,
            // Explicit gap between boxes — defaults to zero, which with
            // mainAxisAlignment.center above would otherwise draw all 6
            // boxes flush against each other.
            fieldOuterPadding: const EdgeInsets.symmetric(horizontal: 2),
            activeColor: palette.primary,
            selectedColor: palette.primary,
            inactiveColor: palette.border,
            // Transparent, not palette.surfaceMuted — these only apply if
            // enableActiveFill is ever turned on (off below, and by
            // default); harmless either way, but transparent matches the
            // sign-in/OTP screens' translucent glass card
            // (auth_otp_screen.dart) rather than pasting an opaque box over
            // it, if a future box style does turn fill on.
            activeFillColor: Colors.transparent,
            selectedFillColor: Colors.transparent,
            inactiveFillColor: Colors.transparent,
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('otpVerifyButton'),
            onPressed: _code.length == widget.length && !widget.busy
                ? () => widget.onCompleted(_code)
                : null,
            child: const Text('Verify'),
          ),
        ),
        const SizedBox(height: 8),
        _secondsLeft > 0
            ? Text(
                'Resend code in 00:${_secondsLeft.toString().padLeft(2, '0')}',
                style: TextStyle(
                  color: palette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              )
            : TextButton(
                onPressed: () {
                  // Rebuild now, so the button is gone before a second tap
                  // can land (not only at the next countdown tick).
                  setState(_startTimer);
                  widget.onResend?.call();
                },
                child: const Text('Resend code'),
              ),
      ],
    );
  }
}
