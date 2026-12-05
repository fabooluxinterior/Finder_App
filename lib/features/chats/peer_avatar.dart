import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../../providers.dart';

/// A profile picture that shows the green online dot while this connected person is in the app.
class PeerAvatar extends ConsumerWidget {
  const PeerAvatar({super.key, required this.peerId, required this.url, required this.name, this.size = 52, this.ring});
  final String peerId;
  final String? url;
  final String name;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(peerOnlineProvider(peerId)).value ?? false;
    return Avatar(url: url, name: name, size: size, online: online, ring: ring);
  }
}
