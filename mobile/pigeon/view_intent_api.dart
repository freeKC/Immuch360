import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/view_intent_api.g.dart',
    kotlinOut: 'android/app/src/main/kotlin/app/alextran/immich/viewintent/ViewIntent.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.alextran.immich.viewintent'),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
class ViewIntentPayload {
  final String? path;
  final String mimeType;
  final String? localAssetId;

  /// Immuch360: the name of the file as the other app gave it (its display name, or the end of its path), null when
  /// it gave none
  final String? name;

  /// Immuch360: what to name in a message when the file cannot be opened: its path, or the link as it was given
  final String? source;

  const ViewIntentPayload({this.path, required this.mimeType, this.localAssetId, this.name, this.source});
}

@HostApi()
abstract class ViewIntentHostApi {
  @async
  ViewIntentPayload? consumeViewIntent();

  /// Immuch360: back to the app that handed the file over ("Open with"), this app staying as it is behind it
  void returnToCaller();
}
