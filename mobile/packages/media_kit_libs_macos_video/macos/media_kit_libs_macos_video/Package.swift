// swift-tools-version: 5.9
// The macOS libraries of media_kit for Immuch360 Desktop: libmpv and the libraries it needs, one xcframework each,
// from a libmpv-macos-* release of github.com/immuch360/libmpv-builds (those of freeKC/Immuch360 up to desktop build
// 24), built from published sources (see ../../IMMUCH360-NOTE.md and ../../NOTICES.md). Swift Package Manager
// downloads each zip once and checks it by its SHA-256 before the app links it. Same targets and products as
// media-kit's package, so media_kit_video finds Mpv as before; Placebo.framework is new (mpv needs libplacebo since
// 0.37).

import PackageDescription

// The pins: paste the lines the run summary of the release prints ("Lines for the Package.swift of the libs package")
// IMMUCH360_LIBMPV_PINS_BEGIN
let libmpvTag = "libmpv-macos-20261206-4"
let libmpvArtifactBase = "https://github.com/immuch360/libmpv-builds/releases/download/\(libmpvTag)/libmpv-xcframeworks_libmpv-macos-20261206-4_macos-universal-video-default"
let libmpvChecksums: [String: String] = [
    "Ass": "cdf9d15eafa0dd3a9234b8f465de22cf62ccb604e1bf81260a876b22f93228e9",
    "Avcodec": "3a2ec1d2c97544b19e199e1a7d2397d5815cef774f094b48335524b77a9b3d67",
    "Avfilter": "4cf7f35116edbd4bf3f590163144662453e3c72a7164aa714f71aa0fe3eeeaa9",
    "Avformat": "9f6fe8928641ea08c0415a350d37f4c528dce628cbb97fb410c65af503ee3947",
    "Avutil": "4cf237dd6e0ad7d42de4952c08457d6c519128ec48fccb20aca34da819c1ce56",
    "Dav1d": "3efc82a29d77e54bf5a7ab881ef6f13bfd43cf7233b9ffb0e5ca32a2936a81ba",
    "Freetype": "31e85a7e25507e4198f0c3180d6f4ca2f2f439ef011f13b8694e35ee1b08531c",
    "Fribidi": "d994475b8037abe9ecdbb15b3bb622f1c19ae147e683a737338c6376113d9cae",
    "Harfbuzz": "7ea6b2432e51b30658c9a19eac442be5699dd3e7afff32970b26d7fcbf3ea558",
    "Mbedcrypto": "cc928d0a1851d402fea1183d326d2a70fa47f9af1e286ecf36cf39af3c1f6f68",
    "Mbedtls": "ef00c04d48b65f0196a8d988c29ce2a8176061892c1beec7636f1892e32d62f7",
    "Mbedx509": "8d6bea0e5110406cabc9e3461b9d013c3b6b86f5d13f6a29cdb369b60c8bc83c",
    "Mpv": "b0d5058dd3116f90e74eced6450ee940e28d361643a1660d0221624654cd482c",
    "Placebo": "c6c1724d418b5ea431d33f6a89f4b51becffe82b7c49f096e427ef44f8657470",
    "Png16": "46097904357e634643d922fd967e15ce6abc4db5feb8c620a4547bc352cc7450",
    "Swresample": "a1fbcb82fe02e6f2bc83413fa074059558156b0b7c295adf178dfc5200c9c5b2",
    "Swscale": "317e85ca552d7c77a6ace0370228b979335baf446b7029f069131eae6d1b5bf6",
    "Uchardet": "d25c71c3afbaa176f88438066395a82203c83e8cdb59e2d36a52d48cfccdffa0",
    "Xml2": "bd2e192e7a2aa8bb9b8c79b81e8ae8c703f909e4d5a86c9d82cfcd6ded9ffef8",
]
// IMMUCH360_LIBMPV_PINS_END

let libmpvTargets = libmpvChecksums.keys.sorted()
let libmpvProductTargets: [String] = ["media_kit_libs_macos_video"] + libmpvTargets

let package = Package(
    name: "media_kit_libs_macos_video",
    platforms: [
        // As media_kit_video, which depends on this package; the frameworks themselves need macOS 12, the oldest
        // system of the app (MACOSX_DEPLOYMENT_TARGET of mobile/macos)
        .macOS("10.9")
    ],
    products: [
        .library(name: "media-kit-libs-macos-video", targets: libmpvProductTargets),
        .library(name: "Mpv", targets: ["Mpv"]),
    ],
    dependencies: [],
    targets: libmpvTargets.map { framework in
        .binaryTarget(
            name: framework,
            url: "\(libmpvArtifactBase)_\(framework).zip",
            checksum: libmpvChecksums[framework]!
        )
    } + [
        .target(
            name: "media_kit_libs_macos_video",
            dependencies: libmpvTargets.map { framework in .target(name: framework) },
            resources: [
                .process("PrivacyInfo.xcprivacy"),
                // The notices and licence texts of the libraries, in the resource bundle of this package inside the
                // app (Contents/Resources/media_kit_libs_macos_video_media_kit_libs_macos_video.bundle)
                .copy("licenses"),
            ]
        )
    ]
)
