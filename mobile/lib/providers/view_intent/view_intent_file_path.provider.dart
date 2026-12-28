import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';

class ViewIntentFilePathNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setPath(String path) {
    if (state == path) {
      return;
    }
    state = path;
  }

  void clear() {
    if (state == null) {
      return;
    }
    state = null;
  }
}

final viewIntentFilePathProvider = NotifierProvider<ViewIntentFilePathNotifier, String?>(
  ViewIntentFilePathNotifier.new,
);

/// Immuch360: the file of the photo or video another app handed over ("Open with") that the viewer of [ref] shows, as
/// AssetPage and the immersive viewer read it; null for any other viewer. Its 360° views open it from there: it is no
/// asset of the device they could find by its id.
///
/// The file is read first: with none (always on the computers and the iPhone, and on Android once its viewer has
/// gone), the timeline of [ref] is not read, so that a ref above every viewer (DesktopOpenedFilesHost on the computers)
/// never builds the main timeline by reading it.
String? viewIntentFileOf(WidgetRef ref) {
  final path = ref.read(viewIntentFilePathProvider);
  if (path == null) {
    return null;
  }
  return ref.read(timelineServiceProvider).origin == TimelineOrigin.deepLink ? path : null;
}
