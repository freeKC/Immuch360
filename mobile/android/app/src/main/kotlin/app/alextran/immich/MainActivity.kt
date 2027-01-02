package app.alextran.immich

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.ext.SdkExtensions
import android.view.MotionEvent
import app.alextran.immich.background.BackgroundEngineLock
import app.alextran.immich.background.BackgroundWorkerApiImpl
import app.alextran.immich.background.BackgroundWorkerFgHostApi
import app.alextran.immich.background.BackgroundWorkerLockApi
import app.alextran.immich.camera.CameraLiveApi
import app.alextran.immich.camera.CameraLiveApiImpl
import app.alextran.immich.camera.CameraLiveViewFactory
import app.alextran.immich.connectivity.ConnectivityApi
import app.alextran.immich.connectivity.ConnectivityApiImpl
import app.alextran.immich.core.AppHealth
import app.alextran.immich.core.AudioTrackChooser
import app.alextran.immich.core.FlatPlayerErrors
import app.alextran.immich.core.FlatPlayerPosition
import app.alextran.immich.core.FlatPlayerSetup
import app.alextran.immich.core.HttpClientManager
import app.alextran.immich.core.ImmichPlugin
import app.alextran.immich.core.NetworkApiPlugin
import app.alextran.immich.djilink.DjiLinkApi
import app.alextran.immich.djilink.DjiLinkApiImpl
import app.alextran.immich.djilink.DjiLinkController
import app.alextran.immich.djilink.DjiLinkVideoViewFactory
import app.alextran.immich.documenttree.DocumentTreePlugin
import me.albemala.native_video_player.NativeVideoPlayerPlugin
import app.alextran.immich.filmdownload.FilmDownloadApi
import app.alextran.immich.filmdownload.FilmDownloadApiImpl
import app.alextran.immich.images.LocalImageApi
import app.alextran.immich.mpv.MpvPlayers
import app.alextran.immich.lightlink.LightLink
import app.alextran.immich.immersive.ImmersiveApi
import app.alextran.immich.immersive.ImmersiveApiImpl
import app.alextran.immich.immersive.isHorizonOsDevice
import app.alextran.immich.pairing.QrScanApi
import app.alextran.immich.pairing.QrScanApiImpl
import app.alextran.immich.images.LocalImagesImpl
import app.alextran.immich.images.NativeImageDecodeApi
import app.alextran.immich.images.NativeImageDecodeImpl
import app.alextran.immich.images.RemoteImageApi
import app.alextran.immich.images.RemoteImagesImpl
import app.alextran.immich.passkey.PasskeyPlugin
import app.alextran.immich.permission.PermissionApi
import app.alextran.immich.permission.PermissionApiImpl
import app.alextran.immich.phoneshare.PhoneShareApi
import app.alextran.immich.phoneshare.PhoneShareApiImpl
import app.alextran.immich.phoneshare.PhoneShareService
import app.alextran.immich.playrelay.PlayRelayChannel
import app.alextran.immich.playrelay.PlayRelayService
import app.alextran.immich.review.StoreReviewApi
import app.alextran.immich.review.StoreReviewApiImpl
import app.alextran.immich.share.ShareFilesPlugin
import app.alextran.immich.spatial.SpatialVideoApi
import app.alextran.immich.spatial.SpatialVideoApiImpl
import app.alextran.immich.spherical.SphericalVideoApi
import app.alextran.immich.spherical.SphericalVideoApiImpl
import app.alextran.immich.splatviewer.SplatViewerApi
import app.alextran.immich.splatviewer.SplatViewerApiImpl
import app.alextran.immich.sync.NativeSyncApi
import app.alextran.immich.sync.NativeSyncApiImpl26
import app.alextran.immich.sync.NativeSyncApiImpl30
import app.alextran.immich.tv.TvApi
import app.alextran.immich.tv.TvApiImpl
import app.alextran.immich.videodecoder.VideoDecoderApi
import app.alextran.immich.videodecoder.VideoDecoderApiImpl
import app.alextran.immich.videodecoder.MediaDecoderTypes
import app.alextran.immich.videothumbnail.VideoThumbnailApi
import app.alextran.immich.videothumbnail.VideoThumbnailApiImpl
import app.alextran.immich.viewintent.ViewIntentPlugin
import com.example.ok_http.RedirectInterceptor
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
  // Previous and next of the asset viewer by the thumbstick of a Meta Quest controller, null on any other device
  private var stickPaging: QuestStickPaging? = null

  // The fragment Flutter would make, with its options, in a class that does not destroy its engine while it loads
  override fun createFlutterFragment(): FlutterFragment =
    AppFlutterFragment().apply { arguments = super.createFlutterFragment().arguments }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    registerPlugins(this, flutterEngine)
    // The DJI drone page: folders picked in the system picker (a drone, a controller or a card over USB), for the
    // engine of the app UI only: the background engines never open the page
    flutterEngine.plugins.add(DocumentTreePlugin())
    // The passkeys of upstream: registered so that its channel answers, but off (BuildConfig.PASSKEYS false)
    flutterEngine.plugins.add(PasskeyPlugin())
    // Only the engine of the app UI hears when the 360° and Spatial 2.5D players close, not the background engines
    SphericalVideoApiImpl.attachEvents(flutterEngine.dartExecutor.binaryMessenger)
    SpatialVideoApiImpl.attachEvents(flutterEngine.dartExecutor.binaryMessenger)
    ImmersiveApiImpl.attachEvents(flutterEngine.dartExecutor.binaryMessenger)
    SplatViewerApiImpl.attachEvents(flutterEngine.dartExecutor.binaryMessenger)
    // "Play from a phone" closes the 360° player or the immersive viewer before it shows a phone's next item
    NativeViewersChannel.attach(flutterEngine.dartExecutor.binaryMessenger)
    PlayRelayChannel.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    // The Stop action of the phone share notification, for the engine that runs the share
    PhoneShareApiImpl.attachEvents(flutterEngine.dartExecutor.binaryMessenger)
    val messenger = flutterEngine.dartExecutor.binaryMessenger
    // Download of a Plex film: its foreground service, and the Pause and Cancel of its notification, for the engine of
    // the app UI, which runs the copy
    FilmDownloadApi.setUp(messenger, FilmDownloadApiImpl(this))
    FilmDownloadApiImpl.attachEvents(messenger)
    // TV detection and the native text dialog of the remote control layout: they need this activity
    TvApi.setUp(messenger, TvApiImpl(this))
    // The scanner of "Connect a TV or computer": it opens activities, so it needs this one
    QrScanApi.setUp(messenger, QrScanApiImpl(this))
    // The review prompt of the store and the store page (the invitation to rate the app): they need this activity
    StoreReviewApi.setUp(messenger, StoreReviewApiImpl(this))
    // The thumbstick paging of the asset viewer, on a Meta Quest only: a phone or a TV keeps its scroll events
    stickPaging = QuestStickPaging.attach(messenger, isHorizonOsDevice())
    // Live view of the Tapo cameras: a platform view and the API that feeds it
    val cameraLiveViews = CameraLiveViewFactory(messenger)
    flutterEngine.platformViewsController.registry.registerViewFactory(CameraLiveViewFactory.VIEW_TYPE, cameraLiveViews)
    CameraLiveApi.setUp(messenger, CameraLiveApiImpl(cameraLiveViews))
    // The stalls of the main thread and why the app ended last time, for the Logs page
    AppHealth.attach(this, messenger)
    // The decoders of the device, for the choice of a film's player (release 46), and libmpv, in the quest flavour only
    // (MpvPlayers of src/quest; nothing in src/phone)
    MediaDecoderTypes.attach(messenger)
    MpvPlayers.register(flutterEngine, this)
    // The light transfer's receiving core (VORQALUX) and the camera of Receive by light, in the phone flavour of a build
    // with the switch on only (LightLink of src/lightlink; src/nolightlink answers that there is no camera)
    LightLink.register(flutterEngine, this)
    // DJI link diagnostics: a DJI remote controller plugged in as a USB accessory, read and counted. Nothing is sent
    // to an aircraft from here; the page is where the pilot sees what arrives.
    DjiLinkApi.setUp(messenger, DjiLinkApiImpl(this))
    DjiLinkController.attachEvents(messenger)
    // The live picture of the DJI link page: a platform view the decoder renders into, receive only
    flutterEngine.platformViewsController.registry.registerViewFactory(
      DjiLinkVideoViewFactory.VIEW_TYPE,
      DjiLinkVideoViewFactory(),
    )
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    // Before super, which reads the Flutter loader to start the engine (see FlutterInjectorPin)
    FlutterInjectorPin.checkBeforeActivity(this)
    super.onCreate(savedInstanceState)
  }

  override fun onResume() {
    super.onResume()
    AppHealth.watch(this, true)
  }

  override fun onPause() {
    AppHealth.watch(this, false)
    super.onPause()
  }

  override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
    // The engine goes away: the 360° and Spatial 2.5D players must not keep it alive
    SphericalVideoApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    SpatialVideoApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    ImmersiveApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    SplatViewerApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    NativeViewersChannel.detach(flutterEngine.dartExecutor.binaryMessenger)
    PlayRelayChannel.detach(flutterEngine.dartExecutor.binaryMessenger)
    PhoneShareApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    FilmDownloadApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    FilmDownloadApiImpl.detachEvents(flutterEngine.dartExecutor.binaryMessenger)
    // The TV dialog must not keep this activity once it is gone
    TvApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    QrScanApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    StoreReviewApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    CameraLiveApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    DjiLinkApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
    DjiLinkController.detachEvents()
    // The camera of Receive by light stops with its engine
    LightLink.unregister(flutterEngine)
    AppHealth.detach()
    stickPaging?.dispose()
    stickPaging = null
    super.cleanUpFlutterEngine(flutterEngine)
  }

  override fun onDestroy() {
    // The app is closed: the phone share served from its engine is gone, its foreground service must not stay
    if (isFinishing) {
      PhoneShareService.stop(this)
      // Nor the relay of "Play on…", served from the same engine
      PlayRelayService.stop(this)
    }
    super.onDestroy()
  }

  /**
   * A gamepad moved: the DJI link page draws the sticks it reads. The event is only looked at, never consumed, and
   * nothing leaves the device because of it (see DjiLinkController.onMotionEvent). A sideways push of the thumbstick of
   * a Meta Quest controller pages the asset viewer while it asks for it (see QuestStickPaging, made on a Meta Quest
   * only), which then takes it.
   */
  override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
    // Only a page that is open reads the sticks; no event ever creates the link's owner
    DjiLinkController.existing()?.onMotionEvent(event)
    return stickPaging?.onGenericMotion(event) == true || super.dispatchGenericMotionEvent(event)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
  }

  companion object {
    fun registerPlugins(ctx: Context, flutterEngine: FlutterEngine) {
      HttpClientManager.initialize(ctx)
      NativeVideoPlayerPlugin.dataSourceFactory = HttpClientManager::createDataSourceFactory
      // One audio language for every player: the flat player of the viewers prefers the one picked last, in it or in
      // the 360° and Spatial players, and a pick in it is remembered for them too. The hooks are static and outlive
      // this activity: they hold the application, never the activity
      val app = ctx.applicationContext
      NativeVideoPlayerPlugin.preferredAudioLanguage = { AudioTrackChooser.rememberedLanguage(app) }
      NativeVideoPlayerPlugin.onAudioLanguageChosen = { language -> AudioTrackChooser.rememberLanguage(app, language) }
      // Its errors in the words of the app: Flutter gets the kind, the codec and the size, never the text of Media3
      NativeVideoPlayerPlugin.errorToken = FlatPlayerErrors::token
      // Its player starts a streamed video from the measured link, and tells Flutter what that link brings. Its
      // position comes 10 times a second on every device (FlatPlayerPosition); the window of a Meta Quest keeps the
      // display's rate while a video plays through DisplayRatePacer
      val positionIntervalMs = FlatPlayerPosition.intervalFor(isHorizonOsDevice())
      NativeVideoPlayerPlugin.playerSetup = { context -> FlatPlayerSetup(context, positionIntervalMs) }
      // The redirects the HTTP client of Dart (package:ok_http) did not expect, on the Logs page: a relative Location
      // it resolved, one it could not follow, an upload a redirect stopped. Static too, and holds nothing
      RedirectInterceptor.onUnusualRedirect = { text -> AppHealth.report("network", text) }
      flutterEngine.plugins.add(NetworkApiPlugin())

      val messenger = flutterEngine.dartExecutor.binaryMessenger
      val backgroundEngineLockImpl = BackgroundEngineLock(ctx)
      BackgroundWorkerLockApi.setUp(messenger, backgroundEngineLockImpl)
      val nativeSyncApiImpl =
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) < 1) {
          NativeSyncApiImpl26(ctx)
        } else {
          NativeSyncApiImpl30(ctx)
        }
      val permissionApiImpl = PermissionApiImpl(ctx)
      NativeSyncApi.setUp(messenger, nativeSyncApiImpl)
      PermissionApi.setUp(messenger, permissionApiImpl)
      LocalImageApi.setUp(messenger, LocalImagesImpl(ctx))
      RemoteImageApi.setUp(messenger, RemoteImagesImpl(ctx))
      NativeImageDecodeApi.setUp(messenger, NativeImageDecodeImpl(ctx))

      BackgroundWorkerFgHostApi.setUp(messenger, BackgroundWorkerApiImpl(ctx))
      ConnectivityApi.setUp(messenger, ConnectivityApiImpl(ctx))
      SphericalVideoApi.setUp(messenger, SphericalVideoApiImpl(ctx))
      SpatialVideoApi.setUp(messenger, SpatialVideoApiImpl(ctx))
      ImmersiveApi.setUp(messenger, ImmersiveApiImpl(ctx))
      SplatViewerApi.setUp(messenger, SplatViewerApiImpl(ctx))
      PhoneShareApi.setUp(messenger, PhoneShareApiImpl(ctx))
      VideoThumbnailApi.setUp(messenger, VideoThumbnailApiImpl())
      VideoDecoderApi.setUp(messenger, VideoDecoderApiImpl())

      flutterEngine.plugins.add(ViewIntentPlugin())
      flutterEngine.plugins.add(ShareFilesPlugin())
      flutterEngine.plugins.add(backgroundEngineLockImpl)
      flutterEngine.plugins.add(nativeSyncApiImpl)
      flutterEngine.plugins.add(permissionApiImpl)
    }

    fun cancelPlugins(flutterEngine: FlutterEngine) {
      val nativeApi =
        flutterEngine.plugins.get(NativeSyncApiImpl26::class.java) as ImmichPlugin?
          ?: flutterEngine.plugins.get(NativeSyncApiImpl30::class.java) as ImmichPlugin?
      nativeApi?.detachFromEngine()
      val permissionApi = flutterEngine.plugins.get(PermissionApiImpl::class.java) as ImmichPlugin?
      permissionApi?.detachFromEngine()
    }
  }
}
