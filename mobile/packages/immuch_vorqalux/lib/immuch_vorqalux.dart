/// The receiving core of the light transfer of Immuch360 (VORQALUX's libvorqalux_rx through dart:ffi). The bindings
/// stay inside this package: the app sees the receiver, its offers, its progress and its result.
library;

export 'src/light_link.dart'
    show
        LightLinkException,
        LightLinkStatus,
        LightOffer,
        LightProgress,
        LightReceiver,
        LightResult,
        lightLinkAbiMajor,
        lightLinkAbiMinor,
        lightLinkBuilt,
        lightLinkStatus,
        lightReceiveDiskNeeded,
        lightReceiveMaxFileSize,
        lightSubmitFrameAddress;
export 'src/light_link_android.dart' show LightLinkAndroid, LightLinkReplay;
export 'src/vorqalux_licenses.dart' show vorqaluxLicenseEntries;
