import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Vouby messages: a message from the Vouby account that lands in every chosen person's Vouby thread.

class VoubyCategory {
  const VoubyCategory(this.id, this.label, this.color, this.tint);
  final String id, label;
  final Color color, tint;
}

/// Same ids and colours as the app (the database accepts exactly these ids).
const voubyCategories = <VoubyCategory>[
  VoubyCategory('announcement', 'Announcement', Color(0xFF2E7CF6), Color(0xFFE3EEFE)),
  VoubyCategory('update', 'App update', Color(0xFF1F9D63), Color(0xFFDDF3E8)),
  VoubyCategory('offer', 'Offer', Color(0xFFFF4A2B), Color(0xFFFFEDE8)),
  VoubyCategory('safety', 'Safety tip', Color(0xFFB8945A), Color(0xFFF4EEE3)),
  VoubyCategory('event', 'Event', Color(0xFF8A5CF6), Color(0xFFEFE8FE)),
];

VoubyCategory voubyCategory(String id) => voubyCategories.firstWhere((c) => c.id == id, orElse: () => voubyCategories.first);

const voubyTitleMax = 60;
const voubyBodyMax = 500;
const voubyLabelMax = 24;
const voubyImageMaxBytes = 5 * 1024 * 1024;
const voubyImageTypes = <String, String>{'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp'};

/// Null when [url] is an acceptable button link, otherwise what is wrong. Only https links with a host are allowed
/// (the database enforces the same rule).
String? voubyLinkProblem(String url) {
  final v = url.trim();
  if (v.isEmpty) return 'Add the link.';
  if (v.length > 500) return 'The link is too long.';
  if (RegExp(r'\s').hasMatch(v)) return 'The link can\'t contain spaces.';
  if (!v.toLowerCase().startsWith('https://')) return 'The link must start with https://';
  final uri = Uri.tryParse(v);
  if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) return 'That doesn\'t look like a web address.';
  return null;
}

/// Null when the picked file may be uploaded, otherwise what is wrong.
String? voubyImageProblem({required String mime, required int bytes}) {
  if (!voubyImageTypes.containsKey(mime)) return 'Use a JPG, PNG or WebP image.';
  if (bytes > voubyImageMaxBytes) return 'The image is over 5 MB.';
  if (bytes == 0) return 'That file is empty.';
  return null;
}

class VoubyImageFile {
  const VoubyImageFile({required this.name, required this.mime, required this.bytes});
  final String name, mime;
  final Uint8List bytes;
}

class VoubySendResult {
  const VoubySendResult({required this.id, required this.recipients, required this.scheduled});
  final String id;
  final int recipients;
  final bool scheduled;
}

class VoubyBroadcast {
  const VoubyBroadcast({
    required this.id,
    required this.category,
    required this.title,
    required this.audience,
    required this.isTest,
    required this.popup,
    required this.hasLink,
    required this.releaseAt,
    required this.releasedAt,
    required this.recipients,
    required this.opened,
    required this.clicked,
    required this.createdAt,
  });
  final String id, category, title, audience;
  final bool isTest, popup, hasLink;
  final DateTime? releaseAt, releasedAt;
  final int recipients, opened, clicked;
  final DateTime createdAt;

  /// Waiting for its send time.
  bool get isScheduled => releasedAt == null;

  factory VoubyBroadcast.fromJson(Map<String, dynamic> m) => VoubyBroadcast(
    id: m['id'] as String,
    category: m['category'] as String,
    title: m['title'] as String,
    audience: m['audience'] as String,
    isTest: m['is_test'] == true,
    popup: m['popup'] == true,
    hasLink: m['has_link'] == true,
    releaseAt: m['release_at'] == null ? null : DateTime.parse(m['release_at'] as String),
    releasedAt: m['released_at'] == null ? null : DateTime.parse(m['released_at'] as String),
    recipients: (m['recipients'] as num?)?.toInt() ?? 0,
    opened: (m['opened'] as num?)?.toInt() ?? 0,
    clicked: (m['clicked'] as num?)?.toInt() ?? 0,
    createdAt: DateTime.parse(m['created_at'] as String),
  );
}
