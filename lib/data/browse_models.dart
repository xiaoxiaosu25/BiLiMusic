import 'package:studio_music_sources/studio_music_sources.dart';

class BrowseViewState {
  double scrollOffset = 0;
  String? focusedRow;
  String tab = 'videos';
  int page = 1;
  int pageSize = 30;
}

class SourceImportPreview {
  const SourceImportPreview({
    required this.source,
    required this.revision,
    required this.duplicateRows,
  });
  final PublicListPreview source;
  final int revision;
  final Set<int> duplicateRows;
}

class SourceImportResult {
  const SourceImportResult(this.added, this.skipped, this.failures);
  final int added, skipped;
  final List<PublicListRow> failures;
}
