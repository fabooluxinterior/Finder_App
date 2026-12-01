import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart' show PhotoManager;

import '../../core/brand.dart';
import '../../core/errors.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../models/security.dart';
import '../../providers.dart';
import 'selfie_camera.dart';
import 'verification_screen.dart' show verificationStatusProvider;

/// True while the selfie flow is on screen (it shows its own "verified" moment, so the app-wide one stays quiet).
final selfieFlowOpen = ValueNotifier<bool>(false);

const _red = Color(0xFFE5484D);

/// Guided selfie check: guidelines, then the camera switches on inside the circle for three photos (front, left,
/// right). The picture of the person for the profile (man or woman) shows each pose.
class SelfieFlow extends ConsumerStatefulWidget {
  const SelfieFlow({super.key, this.wasRejected = false, this.notice});
  final bool wasRejected;

  /// The reviewer's own words (re-verification needed, or declined), shown above the guidelines.
  final VerificationNotice? notice;

  @override
  ConsumerState<SelfieFlow> createState() => _SelfieFlowState();
}

enum _Stage { intro, capture, sending, done }

class _SelfieFlowState extends ConsumerState<SelfieFlow> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  _Stage _stage = _Stage.intro;
  int _pose = 0;
  final _shots = <SelfieShot?>[null, null, null];
  final _yaws = <double?>[null, null, null];
  final _readings = <FaceReading?>[null, null, null];

  /// null: still being checked; true: face fits and the angle is right (shown green); false: retake it (shown red).
  final _ok = <bool?>[null, null, null];

  /// Photos are taken one after another in the background, so a tap moves on at once. [_gen] drops late results after a retake.
  Future<void> _inflight = Future<void>.value();
  int _gen = 0;
  bool _cameraOn = false;
  bool _cameraFailed = false;
  bool _cameraDenied = false;
  bool _busy = false;
  bool _flash = false;
  String? _hint;
  String? _error;
  bool? _approved;
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 450));

  late final SelfieCamera _cam;
  late final FaceReader _reader;

  bool _starting = false;

  @override
  void initState() {
    super.initState();
    // These two providers are autoDispose: with only a read they are thrown away a moment later, and a thrown-away camera
    // refuses to start. Listening keeps them alive exactly as long as this screen is open (and frees the lens after).
    ref.listenManual(selfieCameraProvider, (_, _) {});
    ref.listenManual(faceReaderProvider, (_, _) {});
    _cam = ref.read(selfieCameraProvider);
    _reader = ref.read(faceReaderProvider);
    WidgetsBinding.instance.addObserver(this);
    selfieFlowOpen.value = true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    selfieFlowOpen.value = false;
    _sweep.dispose();
    unawaited(_cam.release()); // the camera is also released when the provider goes away; this makes it immediate
    super.dispose();
  }

  /// Set when the app left the screen while the camera was still starting: it is released as soon as it has started.
  bool _stopAfterStart = false;
  int _retries = 0;
  String _cameraMsg = '';

  /// The camera is only on while a photo can still be taken and the app is in front. The phone's own permission pop-up
  /// makes the app "inactive" for a moment; that must not cancel the start, so only a real move to the background does.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _stopAfterStart = false;
      unawaited(_startCamera());
    } else if (state != AppLifecycleState.inactive) {
      unawaited(_stopCamera());
    }
  }

  Future<void> _startCamera({bool again = false}) async {
    if (_starting || _cameraOn || _stage != _Stage.capture || _pose >= 3) return;
    if (again) setState(() => _cameraFailed = false);
    _starting = true;
    CameraStart result;
    try {
      result = await _cam.init();
    } finally {
      _starting = false;
    }
    if (!mounted) {
      await _cam.release();
      return;
    }
    if (result == CameraStart.ok && (_stage != _Stage.capture || _pose >= 3 || _stopAfterStart)) {
      await _cam.release(); // the person moved on, or the app went away, while it was starting
      return;
    }
    if (result == CameraStart.interrupted) {
      // Not an error: something took focus (the phone's permission pop-up). Try again quietly when it is over.
      if (_retries++ < 3 && _stage == _Stage.capture) {
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (mounted) unawaited(_startCamera());
        });
      }
      return;
    }
    _retries = 0;
    setState(() {
      _cameraOn = result == CameraStart.ok;
      _cameraFailed = result != CameraStart.ok;
      _cameraDenied = result == CameraStart.denied;
      _cameraMsg = result == CameraStart.denied
          ? 'The selfie check needs the camera. Tap Try again and choose Allow. If the phone does not ask, tap Open settings, then Permissions, then Camera, and choose Allow.'
          : 'The front camera could not be started${_cam.lastError == null ? '' : ' (${_cam.lastError})'}. Tap Try again.';
    });
  }

  Future<void> _stopCamera() async {
    if (_starting) {
      _stopAfterStart = true; // let the start finish, then release it
      return;
    }
    if (mounted && _cameraOn) setState(() => _cameraOn = false); // take the preview off the screen first
    await _cam.release();
  }

  bool get _woman => (ref.read(myProfileProvider).value?.gender ?? '').toLowerCase().startsWith('w');
  String get _who => _woman ? 'w' : 'm';
  String _hero(String view) => 'assets/verification/${_who}_$view.webp';
  String _tip(String name) => 'assets/verification/tip_${_woman ? 'woman' : 'man'}_$name.webp';
  static const _poseName = ['front', 'left', 'right'];
  static const _poseLabel = ['Front', 'Left', 'Right'];

  // ---------------------------------------------------------------------------------------------- steps ----
  Future<void> _next() async {
    if (_stage == _Stage.intro) {
      setState(() {
        _stage = _Stage.capture;
        _pose = 0;
        _hint = null;
      });
      await _startCamera();
    } else if (_stage == _Stage.capture) {
      if (_pose >= 3) {
        await _submit();
      } else {
        _capture();
      }
    } else if (_stage == _Stage.done) {
      if (mounted) Navigator.pop(context);
    }
  }

  /// One tap: the screen moves to the next angle at once; the photo is taken and read in the background.
  void _capture() {
    if (!_cameraOn || _pose > 2 || _stage != _Stage.capture) return;
    final idx = _pose, gen = _gen;
    HapticFeedback.lightImpact();
    setState(() {
      _hint = null;
      _error = null;
      _flash = true;
      _pose = idx + 1;
    });
    unawaited(_sweep.forward(from: 0));
    Future<void>.delayed(const Duration(milliseconds: 140), () {
      if (mounted) setState(() => _flash = false);
    });
    _inflight = _inflight.then((_) => _take(idx, gen)).then((_) {
      // The third photo is in: the camera is no longer needed, so the green dot goes out before the check and send.
      if (mounted && gen == _gen && _pose >= 3 && _shots[2] != null) unawaited(_stopCamera());
    });
  }

  /// Only the picture is taken in line (so shots never overlap); the face check runs on its own, in the background.
  Future<void> _take(int idx, int gen) async {
    SelfieShot? shot;
    try {
      shot = await _cam.capture();
    } catch (_) {}
    if (!mounted || gen != _gen) return;
    if (shot == null) {
      setState(() {
        _pose = idx;
        _hint = 'The photo could not be taken${_cam.lastError == null ? '' : ' (${_cam.lastError})'}. Try again.';
      });
      return;
    }
    setState(() => _shots[idx] = shot);
    unawaited(_read(idx, gen, shot));
  }

  Future<void> _read(int idx, int gen, SelfieShot shot) async {
    FaceReading? r;
    try {
      r = await _reader.read(shot);
    } catch (_) {}
    if (!mounted || gen != _gen) return;
    _readings[idx] = r;
    _yaws[idx] = r?.yaw;
    final reading = r;
    var hint = reading == null ? null : poseHint(reading, SelfiePose.values[idx]);
    if (hint == null && reading != null && idx == 2) {
      final a = _yaws[1], b = reading.yaw;
      if (a != null && b != null && a.sign == b.sign) hint = 'Turn the other way for this one.';
    }
    setState(() {
      _ok[idx] = hint == null;
      if (hint != null) _hint = '${_poseLabel[idx]} photo: $hint Tap it to retake.';
    });
  }

  /// Tap a red picture to retake from that angle.
  void _retake(int i) {
    if (_stage != _Stage.capture || _busy || _ok[i] != false) return;
    _gen++;
    setState(() {
      for (var k = i; k < 3; k++) {
        _shots[k] = null;
        _yaws[k] = null;
        _readings[k] = null;
        _ok[k] = null;
      }
      _pose = i;
      _hint = null;
    });
    unawaited(_startCamera());
  }

  /// After the third photo: check all three (face seen, right angles, sides turned opposite ways), then send.
  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hint = null;
    });
    await _inflight;
    if (!mounted) return;
    String? problem;
    var at = 0;
    for (var i = 0; i < 3 && problem == null; i++) {
      final r = _readings[i];
      if (_shots[i] == null || r == null) {
        problem = 'The ${_poseLabel[i].toLowerCase()} photo could not be read. Take it again.';
        at = i;
        break;
      }
      var hint = poseHint(r, SelfiePose.values[i]);
      if (hint == null && i == 2) {
        final a = _yaws[1], b = r.yaw;
        if (a != null && b != null && a.sign == b.sign) hint = 'Turn the other way for this one.';
      }
      if (hint != null) {
        problem = '${_poseLabel[i]} photo: $hint';
        at = i;
      }
    }
    if (problem != null) {
      _gen++;
      setState(() {
        for (var i = at; i < 3; i++) {
          _shots[i] = null;
          _yaws[i] = null;
          _readings[i] = null;
          _ok[i] = null;
        }
        _pose = at;
        _hint = problem;
        _busy = false;
      });
      unawaited(_startCamera()); // something has to be taken again
      return;
    }
    setState(() => _busy = false);
    await _stopCamera();
    await _send();
  }

  Future<void> _send() async {
    setState(() {
      _stage = _Stage.sending;
      _error = null;
    });
    try {
      final backend = ref.read(backendProvider);
      final start = await backend.startVerification();
      // The three poses are checked on this phone; the front photo goes through the existing secure upload.
      await backend.submitVerificationSelfie(start.requestId, _shots[0]!.bytes);
      final status = await backend.verificationStatus();
      ref.invalidate(verificationStatusProvider);
      ref.invalidate(myProfileProvider);
      if (!mounted) return;
      setState(() {
        _approved = status == VerificationStatus.approved;
        _stage = _Stage.done;
      });
    } on AppException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('Something went wrong. Check your connection and try again.');
    }
  }

  void _fail(String m) {
    if (!mounted) return;
    setState(() {
      _error = m;
      _stage = _Stage.capture;
      _gen++;
      _pose = 0;
      _shots.fillRange(0, 3, null);
      _yaws.fillRange(0, 3, null);
      _readings.fillRange(0, 3, null);
      _ok.fillRange(0, 3, null);
    });
    unawaited(_startCamera());
  }

  void _back() {
    if (_stage == _Stage.capture && _pose > 0 && !_busy) {
      _gen++;
      setState(() {
        _shots[_pose - 1] = null;
        _yaws[_pose - 1] = null;
        _readings[_pose - 1] = null;
        _ok[_pose - 1] = null;
        _pose--;
        _hint = null;
      });
      unawaited(_startCamera()); // coming back from the last step: the camera is needed again
    } else if (_stage == _Stage.capture && _pose == 0 && !_busy) {
      setState(() {
        _stage = _Stage.intro;
        _hint = null;
      });
      unawaited(_stopCamera()); // back on the guidelines: no camera
    } else if (_stage == _Stage.intro || _stage == _Stage.done) {
      Navigator.pop(context);
    }
  }

  // ------------------------------------------------------------------------------------------------ UI ----
  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final cam = _stage == _Stage.capture || _stage == _Stage.sending;
    final t = Theme.of(context).textTheme;
    final title = switch (_stage) {
      _Stage.intro => 'Ready to take a selfie?',
      _Stage.capture => [
        'Capture selfie',
        'Turn your head to the left',
        'Turn your head to the right',
        'Check your photos',
      ][_pose],
      _Stage.sending => 'Checking your photos',
      _Stage.done => '',
    };
    final subtitle = switch (_stage) {
      _Stage.intro =>
        widget.notice != null
            ? (widget.notice!.asksAgain ? 'Please take your selfie again.' : 'You can try again whenever you are ready.')
            : widget.wasRejected
            ? 'Your last selfie could not be matched. Follow the guidelines below and try again.'
            : 'Make sure to follow the guidelines below',
      _Stage.capture =>
        _pose == 0
            ? 'Keep your face inside the circle.'
            : _pose == 3
            ? 'All three photos taken. Tap Submit to send them.'
            : 'Turn slowly, like the small picture below.',
      _Stage.sending => 'This takes a few seconds.',
      _Stage.done => '',
    };
    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: _stage == _Stage.done
            ? _result(c, t)
            : LayoutBuilder(
                builder: (context, box) {
                  final ringSize = (cam ? 272.0 : 188.0) * (box.maxHeight / 812).clamp(0.72, 1.1);
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _BackCircle(onTap: _back),
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                          child: Column(
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                child: Column(
                                  key: ValueKey('$_stage$_pose'),
                                  children: [
                                    Text(
                                      title,
                                      textAlign: TextAlign.center,
                                      style: t.headlineSmall?.copyWith(fontSize: 24, fontWeight: FontWeight.w700, color: c.ink),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      subtitle,
                                      textAlign: TextAlign.center,
                                      style: t.bodyMedium?.copyWith(fontSize: 15, height: 1.4, color: c.ink2),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                              _ring(c, ringSize, cam),
                              const SizedBox(height: 20),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 400),
                                switchInCurve: Curves.easeOut,
                                transitionBuilder: (child, a) => FadeTransition(
                                  opacity: a,
                                  child: SlideTransition(
                                    position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(a),
                                    child: child,
                                  ),
                                ),
                                child: cam ? _cameraPanel(c) : _guidelines(c),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                        child: _InkButton(
                          label: _stage == _Stage.intro ? 'Next' : (_pose >= 3 ? 'Submit' : 'Capture selfie'),
                          icon: _stage == _Stage.intro
                              ? null
                              : (_pose >= 3 ? PhosphorIconsFill.checkCircle : PhosphorIconsRegular.camera),
                          arrow: _stage == _Stage.intro,
                          busy:
                              _busy ||
                              _stage == _Stage.sending ||
                              (_stage == _Stage.capture && _pose < 3 && !_cameraOn && !_cameraFailed),
                          onTap: _stage == _Stage.sending || (_stage == _Stage.capture && _pose < 3 && !_cameraOn) ? null : _next,
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// Green once the last photo showed a face that fits the circle, red when it did not, soft orange otherwise.
  Color get _ringColor {
    final last = _pose > 0 && _pose <= 3 ? _ok[_pose - 1] : null;
    return last == true ? const Color(0xFF2FAE6A) : (last == false ? const Color(0xFFE5484D) : const Color(0xFFFFD9CF));
  }

  Widget _ring(FinderColors c, double size, bool cam) {
    final badge = size * 0.23;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 750),
      curve: Curves.easeInOutCubic,
      width: size + 16,
      height: size + 16,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 750),
            curve: Curves.easeInOutCubic,
            width: size,
            height: size,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.surface,
              border: Border.all(color: cam ? _ringColor : c.accent, width: 3),
              boxShadow: const [BoxShadow(color: Color(0x1A111113), blurRadius: 28, offset: Offset(0, 12))],
            ),
            child: ClipOval(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: c.paper == const Color(0xFFF6F6F4) ? const Color(0xFFEFEFF1) : c.surface),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 700),
                    opacity: cam && _cameraOn ? 0 : 1,
                    child: Image.asset(
                      _hero(
                        cam && _pose > 0
                            ? _poseName[_pose.clamp(0, 2)][0] == 'l'
                                  ? 'left'
                                  : 'right'
                            : 'front',
                      ),
                      fit: BoxFit.cover,
                    ),
                  ),
                  if (cam && _cameraOn) Positioned.fill(child: _cam.preview(context)),
                  if (cam && _cameraFailed)
                    Container(
                      color: const Color(0xCC111113),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        _cameraMsg,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 13.5, height: 1.35),
                      ),
                    ),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: _flash ? 0.85 : 0,
                    child: const ColoredBox(color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
          // Progress ring while a photo is being checked.
          if (cam)
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _sweep,
                builder: (_, _) => CustomPaint(size: Size.square(size + 14), painter: _ArcPainter(_sweep.value, c.accent)),
              ),
            ),
          // The blue Verified tick, popping in on the guidelines screen.
          Positioned(
            right: 4,
            bottom: size * 0.04,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              opacity: cam ? 0 : 1,
              child: Container(
                width: badge + 10,
                height: badge + 10,
                decoration: BoxDecoration(
                  color: c.surface,
                  shape: BoxShape.circle,
                  boxShadow: const [BoxShadow(color: Color(0x402E7CF6), blurRadius: 16, offset: Offset(0, 6))],
                ),
                child: Center(
                  child: VerifiedTickPop(key: ValueKey(widget.key), size: badge, delay: const Duration(milliseconds: 450)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The reviewer's typed reason, in their own words.
  Widget _noticeCard(FinderColors c, VerificationNotice n) {
    return Container(
      key: const ValueKey('verification-notice'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.accentSoft,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  n.title,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(n.reason, style: TextStyle(fontSize: 15, height: 1.4, color: c.ink)),
        ],
      ),
    );
  }

  Widget _guidelines(FinderColors c) {
    final items = [
      ('mask', 'Remove your mask for a clear selfie.'),
      ('glasses', 'Take off your glasses to prevent glare or reflections.'),
      ('covered', 'Remove anything that covers your face.'),
      ('light', 'Take your selfie in a well-lit space.'),
    ];
    return Column(
      key: const ValueKey('guidelines'),
      children: [
        if (widget.notice != null) _noticeCard(c, widget.notice!),
        for (final (name, text) in items)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            height: 72,
            padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: c.hair),
              boxShadow: const [BoxShadow(color: Color(0x0A111113), blurRadius: 14, offset: Offset(0, 4))],
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 60,
                  height: 60,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            gradient: const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xFFF3F3F5), Color(0xFFE6E6EA)],
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: name == 'light'
                                  ? Image.asset(_tip(name), width: 60, height: 60, fit: BoxFit.cover)
                                  : Image.asset(_tip(name), height: 52),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: -6,
                        bottom: -6,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: _red,
                            shape: BoxShape.circle,
                            border: Border.all(color: c.surface, width: 2.5),
                          ),
                          child: const Icon(Icons.close_rounded, size: 13, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Container(width: 1, height: 38, color: c.hair),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(fontSize: 15, height: 1.32, fontWeight: FontWeight.w500, color: c.ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cameraPanel(FinderColors c) {
    return Column(
      key: const ValueKey('camera'),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: c.hair),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: _hint != null || _error != null ? _red : (_busy ? c.accent : c.gold),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _error ??
                      _hint ??
                      (_busy ? 'Checking' : (_pose >= 3 ? 'Ready to submit' : (_cameraOn ? 'Camera on' : 'Starting camera'))),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.ink),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
        if (_cameraFailed)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => unawaited(_startCamera(again: true)),
                child: Text(
                  'Try again',
                  style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
                ),
              ),
              if (_cameraDenied)
                TextButton(
                  // The phone stops asking after a refusal; its settings page is the only place to switch the camera on again.
                  onPressed: () => unawaited(PhotoManager.openSetting()),
                  child: Text(
                    'Open settings',
                    style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 22),
              _TrayItem(
                label: _poseLabel[i],
                guide: _hero(_poseName[i]),
                shot: _shots[i]?.bytes,
                active: i == _pose && _stage == _Stage.capture,
                waiting: i < _pose && _shots[i] == null,
                ok: _ok[i],
                onTap: _ok[i] == false ? () => _retake(i) : null,
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _result(FinderColors c, TextTheme t) {
    final ok = _approved == true;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _BackCircle(onTap: _back),
          ),
        ),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ok)
                    const VerifiedTickPop(size: 112, delay: Duration(milliseconds: 200))
                  else
                    Container(
                      width: 112,
                      height: 112,
                      decoration: BoxDecoration(color: c.goldSoft, shape: BoxShape.circle),
                      child: Icon(PhosphorIconsFill.clock, size: 52, color: c.gold),
                    ),
                  const SizedBox(height: 26),
                  Text(
                    ok ? 'You’re verified' : 'A person will check this',
                    textAlign: TextAlign.center,
                    style: t.headlineSmall?.copyWith(fontSize: 26, fontWeight: FontWeight.w700, color: c.ink),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ok
                        ? 'Your Verified badge is now on your profile.'
                        : 'The automatic check was not sure. You will get a notification, usually within a day.',
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(fontSize: 16, height: 1.45, color: c.ink2),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: _InkButton(label: 'Done', arrow: true, onTap: _next),
        ),
      ],
    );
  }
}

class _TrayItem extends StatelessWidget {
  const _TrayItem({
    required this.label,
    required this.guide,
    required this.shot,
    required this.active,
    this.waiting = false,
    this.ok,
    this.onTap,
  });
  final String label;
  final String guide;
  final Uint8List? shot;
  final bool active;

  /// Taken a moment ago and still being saved.
  final bool waiting;

  /// Face check result: true green, false red, null not known yet.
  final bool? ok;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    const green = Color(0xFF2FAE6A), red = Color(0xFFE5484D);
    final border = ok == true ? green : (ok == false ? red : (shot != null ? c.ink : (active ? c.accent : c.hair)));
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFECECEF),
                    border: Border.all(color: border, width: ok == null ? 2 : 3.5),
                  ),
                  child: ClipOval(
                    child: shot != null
                        ? Image.memory(shot!, fit: BoxFit.cover, gaplessPlayback: true)
                        : waiting
                        ? const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)))
                        : Opacity(
                            opacity: active ? 0.7 : 0.35,
                            child: Image.asset(guide, fit: BoxFit.cover),
                          ),
                  ),
                ),
                if (ok != null)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: ok! ? green : red,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.surface, width: 2.5),
                      ),
                      child: Icon(ok! ? Icons.check_rounded : Icons.close_rounded, size: 14, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.ink2),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackCircle extends StatelessWidget {
  const _BackCircle({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      button: true,
      label: 'Back',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: c.surface,
            shape: BoxShape.circle,
            border: Border.all(color: c.hair),
          ),
          child: Icon(PhosphorIconsBold.caretLeft, size: 20, color: c.ink),
        ),
      ),
    );
  }
}

/// The near-black pill used for the main action on this flow.
class _InkButton extends StatelessWidget {
  const _InkButton({required this.label, this.icon, this.arrow = false, this.busy = false, required this.onTap});
  final String label;
  final IconData? icon;
  final bool arrow;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final dim = onTap == null && !busy;
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: dim ? 0.5 : 1,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: c.ink,
            borderRadius: BorderRadius.circular(99),
            boxShadow: const [BoxShadow(color: Color(0x2E111113), blurRadius: 26, offset: Offset(0, 14))],
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: c.paper))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[Icon(icon, size: 20, color: c.paper), const SizedBox(width: 10)],
                    Text(
                      label,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.paper),
                    ),
                    if (arrow) ...[const SizedBox(width: 10), Icon(Icons.arrow_forward_rounded, size: 20, color: c.paper)],
                  ],
                ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter(this.v, this.color);
  final double v;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (v <= 0) return;
    canvas.drawArc(
      Offset.zero & size,
      -math.pi / 2,
      math.pi * 2 * v,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.v != v || old.color != color;
}
