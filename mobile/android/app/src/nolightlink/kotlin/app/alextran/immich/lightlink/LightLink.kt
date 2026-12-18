package app.alextran.immich.lightlink

import io.flutter.embedding.engine.FlutterEngine

// The light transfer is not in this build (the switch IMMUCH360_LIGHT_LINK is off, or the quest flavour): nothing is
// registered, no library of VORQALUX is packaged, and the Dart side (light_link_android.dart of immuch_vorqalux) gets no
// answer on its channel. The build with it uses ../../../../../../lightlink/kotlin/app/alextran/immich/lightlink/LightLink.kt.

/** See the top of this file */
internal object LightLink {
  @Suppress("UNUSED_PARAMETER")
  fun register(engine: FlutterEngine) = Unit
}
