/// When the app plays the stream an Immich server converts while a video plays (Immich 3.0 and later, turned on by its
/// administrator) in place of the files the server keeps, see realtime_rules.dart. A 360°, 180°, 3D or Spatial video
/// keeps its original whatever this says.
enum RealtimeConversion {
  /// By itself when nothing the server keeps plays on the device; offered when the connection or the device is too slow
  automatic,

  /// Nothing by itself and no offer: the button of the player and the one of the failure panel only
  onRequest,

  /// Every ordinary video of the server, from its start
  always,
}
