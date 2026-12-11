import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:audioplayers/audioplayers.dart';

import '../../models/security.dart' show VoicePlayback;
import '../../data/voice_audio.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio_route.dart';
import '../../core/proximity.dart';
import '../../core/theme.dart';
import '../../models/message.dart';
import '../../providers.dart';
import 'words.dart';

/// A sent or received voice note: thin candles are the timeline (the played part turns
/// accent, tap to jump, drag to scrub), quiet words say what it is doing, and a speed chip
/// steps 1×, 1.5×, 2×. Voice notes are downloaded as ciphertext and decrypted on this device
/// just before playback; decrypted audio is held in memory only.
class VoiceBubble extends ConsumerStatefulWidget {
  const VoiceBubble({super.key, required this.message, required this.color});
  final ChatMessage message;
  final Color color;

  /// Set by the open chat: lets a finished voice note hand over to the one right below it.
  static VoiceChain? chain;
  static final _bubbles = <String, _VoiceBubbleState>{};

  /// Tests: called with the id of the note autoplay starts, instead of really playing it.
  @visibleForTesting
  static void Function(String id)? onChainStart;

  /// Voice notes already heard on this phone (this session).
  static final listened = <String>{};
  static final _reportedListen = <String>{};

  @override
  ConsumerState<VoiceBubble> createState() => _VoiceBubbleState();
}

/// What the open chat tells a voice note about its neighbours (see [VoiceBubble.chain]).
abstract class VoiceChain {
  /// The message directly below [m] in the chat, or null when there is none.
  ChatMessage? after(ChatMessage m);

  /// Makes sure that message's bubble is on screen (scrolls to it when it is far away).
  Future<void> reveal(String id);
}

class _VoiceBubbleState extends ConsumerState<VoiceBubble> {
  static _VoiceBubbleState? _active; // starting one voice note pauses another
  static const _candles = 34;
  static const _rates = [1.0, 1.5, 2.0];

  // Created on the first play, not when the bubble is built: a long chat has many voice notes and
  // every player holds a native audio resource.
  late final ProximityScreen _prox; // read once at the start: `ref` cannot be used for the first time inside dispose
  AudioPlayer? _playerOrNull;
  StreamSubscription<bool>? _nearSub;
  late final AudioRoute _audio;
  Timer? _watchdog; // a note that says "playing" but is not moving must never stay that way
  int _idleTicks = 0; // watchdog ticks (500 ms) since the position last moved
  int _stalls = 0;
  Timer? _settle; // a finished note lets go a moment later, so the next one can take over without a flicker

  /// How long the position may stand still while "playing" before the note is nudged (then given up on).
  @visibleForTesting
  static Duration stallAfter = const Duration(milliseconds: 1800);
  final _subs = <StreamSubscription<dynamic>>[];
  VoicePlayback? _playback; // decrypted once, kept so replaying never downloads again
  PlayerState _state = PlayerState.stopped;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  bool _loading = false;
  bool _sourceSet = false;
  bool _failed = false;
  int _rate = 0;
  double? _scrub; // 0..1 while a finger is on the candles

  @override
  void initState() {
    super.initState();
    _prox = ref.read(proximityScreenProvider);
    _audio = ref.read(audioRouteProvider);
    VoiceBubble._bubbles[widget.message.id] = this;
    final ms = widget.message.voice?.millis ?? 0;
    if (ms > 0) _dur = Duration(milliseconds: ms);
  }

  /// The player's state changed. While a voice note plays, holding the phone to the ear turns the screen off (like a call)
  /// and moves the sound to the ear speaker; the clip itself is never touched, so it can not stop or stall because of it.
  @visibleForTesting
  void onPlayerState(PlayerState s) {
    setState(() => _state = s);
    if (s == PlayerState.playing) {
      _settle?.cancel();
      _prox.hold(this);
      _nearSub ??= _prox.nearChanges.listen((near) => unawaited(_audio.earpiece(near)));
      unawaited(_audio.earpiece(_prox.isNear));
      _idleTicks = 0;
      _stalls = 0;
      _watchdog ??= Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(checkStall()));
    } else {
      _watchdog?.cancel();
      _watchdog = null;
      _settle?.cancel();
      // Ended: wait a little before letting go, the next voice note may start straight away (screen stays off, same
      // speaker). Paused or stopped: let go at once.
      final wait = s == PlayerState.completed ? const Duration(seconds: 2) : Duration.zero;
      _settle = Timer(wait, _letGo);
    }
  }

  /// Gives the screen and the phone's audio settings back, unless a voice note is playing again by now.
  void _letGo() {
    if (_playing) return;
    _stopWatching();
    final a = _VoiceBubbleState._active;
    if ((a == null || a == this || !a._playing)) unawaited(_audio.reset());
  }

  void _stopWatching() {
    _settle?.cancel();
    _watchdog?.cancel();
    _watchdog = null;
    _prox.release(this);
    _nearSub?.cancel();
    _nearSub = null;
  }

  /// The player moved on (position event).
  @visibleForTesting
  void onPosition(Duration pos) {
    if (pos != _pos) {
      _idleTicks = 0;
      _stalls = 0;
    }
    setState(() => _pos = pos);
  }

  /// "Playing" with a position that stands still: first try to carry on from the same second, then give up honestly
  /// (the play icon and bar always tell the truth, and a tap loads the note again).
  @visibleForTesting
  Future<void> checkStall() async {
    if (!mounted || !_playing) return;
    if (++_idleTicks * 500 < stallAfter.inMilliseconds) return;
    _idleTicks = 0;
    _stalls++;
    final p = _playerOrNull;
    if (_stalls == 1 && p != null) {
      try {
        await p.seek(_pos);
        await p.resume();
      } catch (_) {}
      return;
    }
    try {
      await p?.pause();
    } catch (_) {}
    if (!mounted) return;
    _sourceSet = false; // the next tap loads it again
    setState(() {
      _state = PlayerState.stopped;
      _failed = true;
    });
    _stopWatching();
    unawaited(_audio.reset());
  }

  /// A received voice note finished: the voice note right below it plays next. Anything else below (text, a photo, a
  /// call, nothing) ends it, and so does the person starting something else in the meantime.
  @visibleForTesting
  Future<void> continueChain() => _continueChain();

  Future<void> _continueChain() async {
    final chain = VoiceBubble.chain;
    if (chain == null || !mounted) return;
    final me = ref.read(backendProvider).currentUserId;
    if (widget.message.senderId == me) return;
    final next = chain.after(widget.message);
    if (next == null || !next.isVoice || next.deleted || next.senderId == me) return;
    await chain.reveal(next.id);
    for (var i = 0; i < 6 && VoiceBubble._bubbles[next.id] == null; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final target = VoiceBubble._bubbles[next.id];
    if (target == null || !target.mounted || target._playing || target._loading) return;
    final a = _active;
    if (a != null && a != this && a._playing) return; // the person already started another one
    final hook = VoiceBubble.onChainStart;
    if (hook != null) {
      hook(next.id);
      return;
    }
    await target._toggle();
  }

  AudioPlayer get _player => _playerOrNull ??= _createPlayer();

  AudioPlayer _createPlayer() {
    final p = speechPlayer();
    _subs
      ..add(
        p.onPlayerStateChanged.listen((s) {
          if (mounted) onPlayerState(s);
        }),
      )
      ..add(
        p.onPositionChanged.listen((pos) {
          if (mounted) onPosition(pos);
        }),
      )
      ..add(
        p.onDurationChanged.listen((d) {
          if (mounted) setState(() => _dur = d);
        }),
      )
      ..add(
        p.onPlayerComplete.listen((_) {
          VoiceBubble.listened.add(widget.message.id);
          // A finished clip has released its source: the next tap loads it again from memory.
          _sourceSet = false;
          if (mounted) setState(() => _pos = Duration.zero);
          unawaited(_continueChain());
        }),
      );
    return p;
  }

  @override
  void dispose() {
    final wasActive = _active == this;
    if (wasActive) _active = null;
    if (VoiceBubble._bubbles[widget.message.id] == this) VoiceBubble._bubbles.remove(widget.message.id);
    _settle?.cancel();
    _watchdog?.cancel();
    _prox.release(this);
    _nearSub?.cancel();
    if (wasActive) unawaited(_audio.reset());
    for (final s in _subs) {
      s.cancel();
    }
    _playerOrNull?.dispose(); // leaving the chat stops playback
    super.dispose();
  }

  bool get _playing => _state == PlayerState.playing;

  Future<void> _setSource() async {
    _playback ??= await ref.read(backendProvider).voicePlayback(widget.message);
    final playback = _playback!;
    // The audio setup is applied BEFORE the clip is loaded (never after): changing it later makes the audio library reload
    // the clip while it is starting, which cut out or silenced the first play of some voice notes.
    if (!kIsWeb) {
      try {
        await _player.setAudioContext(speechContext());
      } catch (_) {}
    }
    if (playback.bytes != null) {
      await _player.setSource(BytesSource(playback.bytes!, mimeType: 'audio/mp4'));
    } else {
      final url = playback.url!;
      final isRemote = url.startsWith('http') || url.startsWith('blob:');
      await _player.setSource(isRemote ? UrlSource(url) : DeviceFileSource(url));
    }
    _sourceSet = true;
  }

  Future<void> _toggle() async {
    if (_playing) {
      try {
        await _player.pause();
      } catch (_) {}
      return;
    }
    if (_failed) setState(() => _failed = false);
    if (!_sourceSet) {
      setState(() => _loading = true);
      try {
        await _setSource();
      } catch (_) {
        if (mounted) setState(() => _failed = true);
      } finally {
        if (mounted) setState(() => _loading = false);
      }
      if (!_sourceSet) return;
    }
    // Starting this one pauses any other; that other player may already be finished or gone.
    final other = _active;
    if (other != null && other != this) {
      try {
        await other._playerOrNull?.pause();
      } catch (_) {}
    }
    _active = this;
    // First time someone else's voice note is played: the sender sees "listened" in Message info.
    final backend = ref.read(backendProvider);
    if (widget.message.senderId != backend.currentUserId && VoiceBubble._reportedListen.add(widget.message.id)) {
      backend.markListened(widget.message.id);
    }
    try {
      // Each play starts on the loudspeaker; the ear speaker takes over (natively) once the phone is held to the ear.
      // (The audio setup was already applied before the clip was loaded, see _setSource.)
      await _player.setPlaybackRate(_rates[_rate]);
      await _player.resume();
    } catch (_) {
      // The player lost its source (finished, or the phone reclaimed it): load again and retry once.
      try {
        await _setSource();
        await _player.setPlaybackRate(_rates[_rate]);
        await _player.resume();
      } catch (_) {
        if (mounted) setState(() => _failed = true);
      }
    }
  }

  Future<void> _cycleSpeed() async {
    setState(() => _rate = (_rate + 1) % _rates.length);
    if (_sourceSet) {
      try {
        await _player.setPlaybackRate(_rates[_rate]);
      } catch (_) {}
    }
  }

  Future<void> _seekTo(double f) async {
    if (!_sourceSet || _dur == Duration.zero) return;
    try {
      await _player.seek(Duration(milliseconds: (f * _dur.inMilliseconds).round()));
    } catch (_) {}
  }

  static String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final ink = widget.color;
    final progress = _scrub ?? (_dur.inMilliseconds == 0 ? 0.0 : (_pos.inMilliseconds / _dur.inMilliseconds).clamp(0.0, 1.0));
    final heard = VoiceBubble.listened.contains(widget.message.id);

    final Widget words;
    if (_failed) {
      words = Text('Couldn’t play. Tap to retry', style: TextStyle(fontSize: 12, color: fc.accent));
    } else if (_playing) {
      words = WordsLine(words: 'playing', size: 12, color: ink.withValues(alpha: 0.7));
    } else if (_pos > Duration.zero) {
      words = Text('Paused', style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.7)));
    } else if (heard) {
      words = Text(
        'Listened',
        style: TextStyle(fontSize: 12, color: fc.accent, fontWeight: FontWeight.w600),
      );
    } else {
      words = Text('Voice note', style: TextStyle(fontSize: 12, color: ink.withValues(alpha: 0.7)));
    }

    final seed = widget.message.id;
    return SizedBox(
      width: 232,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 38),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _failed ? _toggle : null,
                    child: Align(alignment: Alignment.centerLeft, child: words),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Playback speed',
                  child: GestureDetector(
                    onTap: _cycleSpeed,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(
                        border: Border.all(color: ink.withValues(alpha: 0.55), width: 1),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${_rates[_rate] == 1.5 ? '1.5' : _rates[_rate].toInt()}×',
                        style: TextStyle(fontSize: 11, color: ink.withValues(alpha: 0.8)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _fmt(
                    _scrub != null && _dur > Duration.zero
                        ? Duration(milliseconds: (_scrub! * _dur.inMilliseconds).round())
                        : (_playing || _pos > Duration.zero ? _pos : _dur),
                  ),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ink.withValues(alpha: 0.7),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Semantics(
                button: true,
                label: _playing ? 'Pause' : 'Play',
                child: InkResponse(
                  radius: 20,
                  onTap: _loading ? null : _toggle,
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: _loading
                        ? Padding(
                            padding: const EdgeInsets.all(9),
                            child: CircularProgressIndicator(strokeWidth: 1.6, color: ink),
                          )
                        : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 24, color: ink),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final w = box.maxWidth;
                    double frac(Offset p) => (p.dx / w).clamp(0.0, 1.0);
                    return Semantics(
                      slider: true,
                      label: 'Voice note position',
                      value: _fmt(_pos),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) => _seekTo(frac(d.localPosition)),
                        onHorizontalDragStart: (d) => setState(() => _scrub = frac(d.localPosition)),
                        onHorizontalDragUpdate: (d) => setState(() => _scrub = frac(d.localPosition)),
                        onHorizontalDragEnd: (_) async {
                          final f = _scrub;
                          setState(() => _scrub = null);
                          if (f != null) await _seekTo(f);
                        },
                        child: SizedBox(
                          height: 30,
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.centerLeft,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  for (var i = 0; i < _candles; i++)
                                    Container(
                                      width: 2,
                                      height: 6.0 + ((seed.codeUnitAt(i % seed.length) * (i + 3)) % 20),
                                      decoration: BoxDecoration(
                                        color: (i / _candles) < progress ? ink : ink.withValues(alpha: 0.3),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                ],
                              ),
                              if (_playing || _scrub != null || _pos > Duration.zero)
                                Positioned(
                                  left: (progress * w - 1).clamp(0.0, w - 1.5),
                                  top: 2,
                                  bottom: 2,
                                  child: Container(
                                    width: 1.5,
                                    decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(2)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
