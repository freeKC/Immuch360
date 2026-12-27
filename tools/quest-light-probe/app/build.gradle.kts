import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.android")
}

// VORQALUX at the pin the app uses (the submodule mobile/packages/immuch_vorqalux/third_party/vorqalux, Apache-2.0):
// RxNative.kt, the JNI declarations of the receiving library, copied alone before any compilation, never edited; its
// LICENSE and NOTICE go into the APK's assets. Fetch it with
//   git submodule update --init --depth 1 mobile/packages/immuch_vorqalux/third_party/vorqalux
val vorqalux: File = rootDir.resolve("../../mobile/packages/immuch_vorqalux/third_party/vorqalux").canonicalFile
val rxNative = "com/vorqalux/sdk/internal/RxNative.kt"
val vorqaluxKotlin: File = vorqalux.resolve("apps/android/sdk/src/main/java")
val generated: File = layout.buildDirectory.get().asFile.resolve("generated/vorqalux")

// libvorqalux_rx.so for arm64-v8a, out of the published arm64 APK of release v3.4.11-62 (scripts/fetch_rx_library.py,
// rx-library.lock.json): -PrxLibDir=<folder holding arm64-v8a/libvorqalux_rx.so>. Without it the APK has no library and
// only the inventory and the matrix without a receiver can run; the CI always gives it.
val rxLibDir: String? = providers.gradleProperty("rxLibDir").orNull

if (!vorqaluxKotlin.resolve(rxNative).isFile) {
  throw GradleException(
    "VORQALUX's $rxNative is missing: git submodule update --init --depth 1 mobile/packages/immuch_vorqalux/third_party/vorqalux",
  )
}

val vorqaluxSources = tasks.register<Sync>("vorqaluxSources") {
  into(generated)
  from(vorqaluxKotlin) {
    include(rxNative)
    into("kotlin")
  }
  from(vorqalux) {
    include("LICENSE", "NOTICE")
    into("assets/vorqalux")
  }
}

android {
  namespace = "com.aprogsys.immuch360.lightprobe"
  compileSdk = 36

  defaultConfig {
    applicationId = "com.aprogsys.immuch360.lightprobe"
    // Horizon OS v74 and later run Android 14; 32 lets an older headset install it and say what it lacks
    minSdk = 32
    targetSdk = 34
    versionCode = 1
    versionName = "0.1.0"
    ndk { abiFilters += "arm64-v8a" }
  }

  flavorDimensions += "feature"
  productFlavors {
    // horizonos.feature.HEADSET_CAMERA required="false": the one the app would declare (the store listing keeps the
    // Quest 2 and Pro)
    create("optional") {
      dimension = "feature"
      manifestPlaceholders["headsetCameraRequired"] = "false"
      buildConfigField("boolean", "FEATURE_REQUIRED", "false")
    }
    // required="true", as Meta's samples: does only that make the passthrough cameras show?
    create("required") {
      dimension = "feature"
      applicationIdSuffix = ".required"
      versionNameSuffix = "-required"
      manifestPlaceholders["headsetCameraRequired"] = "true"
      buildConfigField("boolean", "FEATURE_REQUIRED", "true")
    }
  }

  buildFeatures { buildConfig = true }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }

  sourceSets {
    getByName("main") {
      java.srcDirs("src/main/kotlin", generated.resolve("kotlin"))
      assets.srcDir(generated.resolve("assets"))
      if (rxLibDir != null) jniLibs.srcDir(rxLibDir)
    }
    getByName("test") { java.srcDirs("src/test/kotlin") }
  }

  packaging {
    jniLibs {
      useLegacyPackaging = false
      // The published library as it is, byte for byte (the CI compares its SHA-256): never stripped again
      keepDebugSymbols += "**/libvorqalux_rx.so"
    }
  }
}

tasks.withType<Test>().configureEach {
  // The library of the Linux desktop build, for the tests that call the real receiver on the JVM
  systemProperty("probe.rx.linux.dir", System.getenv("PROBE_RX_LINUX_DIR") ?: "")
  systemProperty("probe.rx.required", System.getenv("PROBE_RX_REQUIRED") ?: "")
  testLogging {
    events("passed", "skipped", "failed")
    showStandardStreams = true
    exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
  }
}

kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

tasks.named("preBuild") { dependsOn(vorqaluxSources) }

dependencies {
  testImplementation("junit:junit:4.13.2")
}
