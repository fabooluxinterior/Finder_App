import 'package:flutter/material.dart';

/// A message sent from the admin dashboard to people's Vouby chat. Content is written by staff; nothing in it is secret.

enum BroadcastCategory {
  announcement('Announcement', Color(0xFF2E7CF6), Color(0xFFE3EEFE), Color(0xFF1B2E4E)),
  update('App update', Color(0xFF1F9D63), Color(0xFFDDF3E8), Color(0xFF173A2B)),
  offer('Offer', Color(0xFFFF4A2B), Color(0xFFFFEDE8), Color(0xFF4A2219)),
  safety('Safety tip', Color(0xFFB8945A), Color(0xFFF4EEE3), Color(0xFF3D3321)),
  event('Event', Color(0xFF8A5CF6), Color(0xFFEFE8FE), Color(0xFF32224F));

  const BroadcastCategory(this.label, this.color, this.tint, this.darkTint);
  final String label;
  final Color color;

  /// Tag background on light screens / dark screens.
  final Color tint, darkTint;

  /// An unknown id (a newer server) falls back to a plain announcement.
  static BroadcastCategory fromId(Object? id) => values.where((c) => c.name == id).firstOrNull ?? announcement;
}

/// Null when [url] may be opened from a message button: https only, with a real host, no spaces. The database applies the
/// same rule when a message is created; this is the second check on the phone.
Uri? safeBroadcastLink(String? url) {
  final v = url?.trim() ?? '';
  if (v.isEmpty || v.length > 500 || RegExp(r'\s').hasMatch(v)) return null;
  final uri = Uri.tryParse(v);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty || !uri.host.contains('.')) return null;
  if (uri.userInfo.isNotEmpty) return null;
  return uri;
}

@immutable
class VoubyBroadcastRow {
  const VoubyBroadcastRow({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    required this.deliveredAt,
    this.imagePath,
    this.linkLabel,
    this.linkUrl,
    this.linkStyle = 'solid',
    this.opened = false,
    this.clicked = false,
  });
  final String id, title, body;
  final BroadcastCategory category;
  final DateTime deliveredAt;
  final String? imagePath, linkLabel, linkUrl;
  final String linkStyle;
  final bool opened, clicked;

  VoubyBroadcastRow copyWith({bool? opened, bool? clicked}) => VoubyBroadcastRow(
    id: id,
    category: category,
    title: title,
    body: body,
    deliveredAt: deliveredAt,
    imagePath: imagePath,
    linkLabel: linkLabel,
    linkUrl: linkUrl,
    linkStyle: linkStyle,
    opened: opened ?? this.opened,
    clicked: clicked ?? this.clicked,
  );

  /// How a message is kept on this phone (same names as the server's, so [fromJson] reads both).
  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category.name,
    'title': title,
    'body': body,
    'delivered_at': deliveredAt.toUtc().toIso8601String(),
    'image_path': imagePath,
    'link_label': linkLabel,
    'link_url': linkUrl,
    'link_style': linkStyle,
    'opened_at': opened ? deliveredAt.toUtc().toIso8601String() : null,
    'clicked_at': clicked ? deliveredAt.toUtc().toIso8601String() : null,
  };

  factory VoubyBroadcastRow.fromJson(Map<String, dynamic> m) => VoubyBroadcastRow(
    id: m['id'] as String,
    category: BroadcastCategory.fromId(m['category']),
    title: m['title'] as String,
    body: m['body'] as String,
    deliveredAt: DateTime.parse(m['delivered_at'] as String).toLocal(),
    imagePath: m['image_path'] as String?,
    linkLabel: m['link_label'] as String?,
    linkUrl: m['link_url'] as String?,
    linkStyle: (m['link_style'] as String?) == 'outline' ? 'outline' : 'solid',
    opened: m['opened_at'] != null,
    clicked: m['clicked_at'] != null,
  );
}
