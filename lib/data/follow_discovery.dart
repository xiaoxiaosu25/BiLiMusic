import 'package:studio_music_sources/studio_music_sources.dart';

import 'search_policy.dart';

String followPickKey(MediaEntry entry) =>
    '${entry.ref.provider}:${entry.ref.id}';

bool isMusicUpload(MediaEntry entry) => switch (searchPartition(entry)) {
  'original' ||
  'mv' ||
  'radio' ||
  'other' ||
  'live' ||
  'fan' ||
  'cover' ||
  'perform' ||
  'vocaloid' ||
  'ai' => true,
  _ => false,
};
