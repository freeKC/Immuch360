// The light probe of the Meta Quest 3 (lot QUEST-LIGHT-RX-0): a standalone Android app, outside mobile/, with no Flutter
// and no Rust build. See README.md.
pluginManagement {
  repositories {
    google()
    mavenCentral()
    gradlePluginPortal()
  }
}

dependencyResolutionManagement {
  repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
  repositories {
    google()
    mavenCentral()
  }
}

rootProject.name = "quest-light-probe"
include(":app")
