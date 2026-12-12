import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio_route.dart';
import '../../core/call_ringer.dart';
import '../../core/errors.dart';
import '../../core/ringtones.dart';
import '../../core/feedback.dart';
import '../../core/proximity.dart';
import '../../data/backend.dart';
import '../../core/widgets.dart';
import '../../models/profile.dart';
import '../../models/voice_call.dart';
import '../../providers.dart';
import 'call_engine.dart';

/// A real voice call. Outgoing: rings the other person (the server checks they may be called), then connects the audio
/// once they answer. Incoming: shows Accept / Decline. The audio is carried by ZEGOCLOUD; this is not our end-to-end
/// encrypted chat, and the screen says so.
class LiveCallScreen extends ConsumerStatefulWidget {
  const LiveCallScreen.outgoing({super.key, required PublicProfile this.peer}) : incoming = null;
  const LiveCallScreen.incoming({super.key, required VoiceCall this.incoming}) : peer = null;

  final PublicProfile? peer;
  final VoiceCall? incoming;

  @override
  ConsumerState<LiveCallScreen> createState() => _LiveCallScreenState();
}

/// What the call screen returns when it closed because the microphone was refused (the chat then offers Settings).
const micDeniedResult = 'microphone_denied';

enum _Phase { starting, ringing, connecting, live, ended }

class _LiveCallScreenState extends ConsumerState<LiveCallScreen> {
  Timer? _poll;
  Timer? _tick;
  StreamSubscription<bool>? _remoteSub;
  StreamSubscription<String>? _dropSub;
  StreamSubscription<bool>? _nearSub;
  StreamSubscription<String>? _routeSub;
  Timer? _reapply;
  var _route = '';
  var _showRoute = false; // long-press the name: shows where the call's sound is going (for a bug report)
  var _healed = 0;
  late final CallEngine _engine = ref.read(callEngineProvider);
  late final FinderBackend _backend = ref.read(backendProvider);
  late final ProximityScreen _prox = ref.read(proximityScreenProvider);
  late final AudioRoute _audio = ref.read(audioRouteProvider);
  late final CallRinger _ringer = ref.read(callRingerProvider);
  _Phase _phase = _Phase.starting;
  String? _callId;
  String? _message;
  var _muted = false;
  var _speaker = false;
  var _secs = 0;
  var _joined = false;
  var _closing = false;
  var _micDenied = false;

  /// With the call connected and the speaker off the phone is at the ear: the screen goes off there (like a normal call),
  /// and stays on with the speaker, while ringing, and once the call is over.
  void _syncProximity() {
    final atEar = !_closing && !_speaker && (_phase == _Phase.connecting || _phase == _Phase.live);
    if (atEar) {
      _prox.hold(this);
    } else {
      _prox.release(this);
    }
  }

  bool get _incoming => widget.incoming != null;
  String get _name => widget.peer?.firstName ?? widget.incoming?.callerName ?? 'Vouby';

  @override
  void initState() {
    super.initState();
    _engine;
    _backend;
    _prox; // read now: `ref` cannot be used for the first time inside dispose
    _audio;
    _ringer; // read now: `ref` cannot be used for the first time inside dispose
    // Phone against the ear: the sound is forced to the ear speaker (never the loudspeaker); taken away: back to the Speaker button.
    _nearSub = _prox.nearChanges.listen((near) {
      if (_closing || (_phase != _Phase.connecting && _phase != _Phase.live)) return;
      _healed = 0;
      unawaited(_engine.setSpeaker(near ? false : _speaker));
      // The phone can re-pick its speaker a moment after the screen goes off or on: set it once more when it has settled.
      _reapply?.cancel();
      _reapply = Timer(const Duration(milliseconds: 600), () {
        if (!_closing && mounted) unawaited(_engine.setSpeaker(_prox.isNear ? false : _speaker));
      });
    });
    _routeSub = _engine.route.listen((r) {
      if (!mounted) return;
      setState(() => _route = r);
      // At the ear but the engine says Speaker: put it back (a few tries, never a loop).
      if (_prox.isNear && !_speaker && r == 'Speaker' && _healed < 3 && !_closing) {
        _healed++;
        unawaited(_engine.setSpeaker(false));
      }
    });
    unawaited(_incoming ? _initIncoming() : _initOutgoing());
  }

  Future<void> _initOutgoing() async {
    final backend = _backend;
    try {
      if (!await _engine.ensureMicrophone()) {
        _micDenied = true;
        return await _finish('Allow the microphone to make calls. You can change it in your phone’s settings.');
      }
      _callId = await backend.callStart(widget.peer!.id);
    } on AppException catch (e) {
      return await _finish(e.message);
    } catch (_) {
      return await _finish('Couldn’t start the call. Try again.');
    }
    if (!mounted) return;
    setState(() => _phase = _Phase.ringing);
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
  }

  Future<void> _initIncoming() async {
    _callId = widget.incoming!.id;
    if (!mounted) return;
    // Opened from an old "is calling you" notification: ask the server first. A call that was cancelled, missed or answered
    // elsewhere closes quietly, with no ring screen and no tone (before, it rang for a moment and then vanished).
    try {
      final c = await _backend.callGet(_callId!);
      if (!mounted || _closing) return;
      final st = c?.state ?? 'ended';
      if (st != 'ringing') {
        _closing = true;
        Navigator.of(context).pop();
        return;
      }
    } catch (_) {
      /* no answer from the server: carry on, the 2-second check below settles it */
    }
    if (!mounted || _closing) return;
    setState(() => _phase = _Phase.ringing);
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
    // The receiver hears the chosen ringtone (not the phone's own) for as long as the call rings.
    final tone = await ref.read(callRingtoneProvider.notifier).load();
    if (!mounted || _closing || _phase != _Phase.ringing) return;
    unawaited(_ringer.start(tone));
  }

  Future<void> _check() async {
    final id = _callId;
    if (id == null || _closing) return;
    try {
      final c = await _backend.callGet(id);
      if (!mounted || _closing) return;
      final state = c?.state ?? 'ended';
      if (state == 'accepted' && !_joined && _phase == _Phase.ringing) {
        await _join();
      } else if (!(state == 'ringing' || state == 'accepted')) {
        _finish(switch (state) {
          'declined' => _incoming ? 'Call ended' : '$_name couldn’t take the call.',
          'missed' => _incoming ? 'Missed call' : '$_name didn’t answer.',
          'cancelled' => 'Call cancelled',
          _ => 'Call ended',
        });
      }
    } catch (_) {
      /* try again on the next tick */
    }
  }

  Future<void> _join() async {
    _joined = true;
    unawaited(_ringer.stop());
    Fx.instance.quiet = true; // app sounds must not disturb the call's audio route
    unawaited(_audio.voiceKeys(true)); // the volume buttons change the call volume
    if (mounted) setState(() => _phase = _Phase.connecting);
    _syncProximity();
    try {
      final creds = await _backend.callCredentials(_callId!);
      _remoteSub = _engine.remoteConnected.listen((up) {
        if (!mounted || _closing) return;
        if (up && _phase != _Phase.live) {
          setState(() => _phase = _Phase.live);
          _syncProximity();
          unawaited(_engine.setSpeaker(_speaker)); // the call just connected: make sure the sound is where the button says
          _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _secs++));
        } else if (!up && _phase == _Phase.live) {
          unawaited(_hangUp('Call ended'));
        }
      });
      _dropSub = _engine.dropped.listen((code) {
        if (mounted && !_closing) unawaited(_hangUp('The call lost its connection ($code).', true));
      });
      await _engine.join(creds);
    } on AppException catch (e) {
      await _hangUp(e.message);
    } catch (e) {
      final code = e is StateError ? e.message : e.runtimeType.toString();
      await _hangUp('Couldn’t connect the call ($code). Try again.', true);
    }
  }

  Future<void> _accept() async {
    unawaited(_ringer.stop());
    try {
      if (!await _engine.ensureMicrophone()) {
        _micDenied = true;
        await _decline();
        return await _finish('Allow the microphone to take calls. You can change it in your phone’s settings.');
      }
      final state = await _backend.callRespond(_callId!, true);
      if (state == 'accepted') {
        await _join();
      } else {
        _finish(state == 'missed' ? 'Missed call' : 'Call ended');
      }
    } on AppException catch (e) {
      _finish(e.message);
    } catch (_) {
      _finish('Couldn’t answer the call. Try again.');
    }
  }

  Future<void> _decline() async {
    unawaited(_ringer.stop());
    try {
      await _backend.callRespond(_callId!, false);
    } catch (_) {}
  }

  /// Hang up (or cancel / decline) and leave the screen.
  Future<void> _hangUp([String? message, bool long = false]) async {
    if (_closing) return;
    _closing = true;
    unawaited(_ringer.stop());
    _syncProximity();
    _poll?.cancel();
    _tick?.cancel();
    final id = _callId;
    try {
      if (id != null) await _backend.callEnd(id);
    } catch (_) {}
    await _engine.leave();
    if (!mounted) return;
    if (message == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _phase = _Phase.ended;
        _message = message;
      });
      await Future<void>.delayed(Duration(milliseconds: long ? 7000 : 1500));
      if (mounted) Navigator.pop(context);
    }
  }

  /// The call is already over on the server: just release the audio and show why.
  Future<void> _finish(String message) async {
    if (_closing) return;
    _closing = true;
    unawaited(_ringer.stop());
    _syncProximity();
    _poll?.cancel();
    _tick?.cancel();
    await _engine.leave();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.ended;
      _message = message;
    });
    await Future<void>.delayed(const Duration(milliseconds: 1800));
    if (mounted) Navigator.pop(context, _micDenied ? micDeniedResult : null);
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    _remoteSub?.cancel();
    _dropSub?.cancel();
    _nearSub?.cancel();
    _routeSub?.cancel();
    _reapply?.cancel();
    unawaited(_ringer.stop());
    Fx.instance.quiet = false;
    unawaited(_audio.voiceKeys(false));
    _prox.release(this);
    if (!_closing) {
      _closing = true;
      final id = _callId;
      if (id != null) unawaited(_backend.callEnd(id).then((_) {}, onError: (_) {}));
      unawaited(_engine.leave());
    }
    super.dispose();
  }

  String get _clock => '${(_secs ~/ 60).toString().padLeft(2, '0')}:${(_secs % 60).toString().padLeft(2, '0')}';

  String get _status => switch (_phase) {
    _Phase.starting => 'Calling…',
    _Phase.ringing => _incoming ? 'Incoming voice call' : 'Ringing…',
    _Phase.connecting => 'Connecting…',
    _Phase.live => _clock,
    _Phase.ended => _message ?? 'Call ended',
  };

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0E0E10);
    final ringingIn = _incoming && _phase == _Phase.ringing;
    return PopScope(
      canPop: _phase == _Phase.ended,
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            // Full width, always: a Column is only as wide as its widest child, and without a button row (the caller
            // while ringing) everything was centred on that narrow strip and sat to the left of the screen.
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(height: 24),
                  const Spacer(),
                  Avatar(url: widget.peer?.primaryPhoto, name: _name, size: 132),
                  const SizedBox(height: 28),
                  GestureDetector(
                    onLongPress: () => setState(() => _showRoute = !_showRoute),
                    child: Text(
                      _name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (_showRoute)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Audio: ${_route.isEmpty ? 'unknown' : _route} · ear ${_prox.isNear ? 'yes' : 'no'} · speaker button ${_speaker ? 'on' : 'off'}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                    ),
                  const SizedBox(height: 12),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      _status,
                      key: ValueKey(_status),
                      style: TextStyle(
                        color: _phase == _Phase.ended && _message != null ? const Color(0xFFFF8A80) : Colors.white70,
                        fontSize: 16,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const Spacer(),
                  if (_phase == _Phase.live || _phase == _Phase.connecting)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _Round(
                          icon: _muted ? Icons.mic_off_rounded : Icons.mic_none_rounded,
                          label: 'Mute',
                          on: _muted,
                          onTap: () {
                            setState(() => _muted = !_muted);
                            unawaited(_engine.setMuted(_muted));
                          },
                        ),
                        _Round(
                          icon: _speaker ? Icons.volume_up_rounded : Icons.volume_down_rounded,
                          label: 'Speaker',
                          on: _speaker,
                          onTap: () {
                            setState(() => _speaker = !_speaker);
                            _syncProximity(); // speaker on: the screen stays on; off: it follows the ear again
                            unawaited(_engine.setSpeaker(_speaker));
                          },
                        ),
                      ],
                    ),
                  const SizedBox(height: 48),
                  if (ringingIn)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _Action(
                          color: const Color(0xFFE5484D),
                          icon: Icons.call_end_rounded,
                          label: 'Decline',
                          onTap: () async {
                            await _decline();
                            await _finish('Call declined');
                          },
                        ),
                        _Action(color: const Color(0xFF30A46C), icon: Icons.call_rounded, label: 'Accept', onTap: _accept),
                      ],
                    )
                  else if (_phase != _Phase.ended)
                    _Action(color: const Color(0xFFE5484D), icon: Icons.call_end_rounded, label: 'End call', onTap: _hangUp),
                  const SizedBox(height: 48),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.color, required this.icon, required this.label, required this.onTap});
  final Color color;
  final IconData icon;
  final String label;
  final FutureOr<void> Function() onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Material(
      color: color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => onTap(),
        child: SizedBox(width: 72, height: 72, child: Icon(icon, color: Colors.white, size: 32)),
      ),
    ),
  );
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.label, required this.on, required this.onTap});
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        button: true,
        label: label,
        toggled: on,
        child: Material(
          color: on ? Colors.white : Colors.white12,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 62, height: 62, child: Icon(icon, color: on ? Colors.black : Colors.white, size: 28)),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
    ],
  );
}

/// Shows the incoming-call screen when someone rings this phone while Vouby is open (and once at start, when the app
/// was opened from the "is calling you" notification). Renders nothing.
class IncomingCallWatcher extends ConsumerStatefulWidget {
  const IncomingCallWatcher({super.key, this.interval = const Duration(seconds: 4)});
  final Duration interval;

  @override
  ConsumerState<IncomingCallWatcher> createState() => _IncomingCallWatcherState();
}

class _IncomingCallWatcherState extends ConsumerState<IncomingCallWatcher> with WidgetsBindingObserver {
  Timer? _timer;
  var _busy = false;
  final _seen = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.interval, (_) => _look());
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_look());
  }

  Future<void> _look() async {
    if (_busy || !mounted) return;
    final backend = ref.read(backendProvider);
    if (!backend.liveCalls) return;
    _busy = true;
    try {
      final call = await backend.callIncoming();
      if (call == null || !mounted || !_seen.add(call.id)) return;
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => LiveCallScreen.incoming(incoming: call)));
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
