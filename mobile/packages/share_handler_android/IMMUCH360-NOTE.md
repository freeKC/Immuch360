Copy of `share_handler_android` 0.0.11 (MIT, Copyright (c) 2022 Micro Enterprise Technologies LLC DBA Shout, see
`LICENSE`), the newest version on pub.dev on 31 December 2026 (archive SHA-256
`caf555b933dc72783aa37fef75688c7b86bd6f7bc17d80fbf585bc42f123cc8d`), from
https://github.com/AboutShout/share_handler/tree/main/share_handler_android. Used through `dependency_overrides` in
`mobile/pubspec.yaml`, so that the dependency line (`share_handler`) stays the one of upstream Immich. The Dart side, the
iOS plugin and the platform interface are upstream's.

Left out: `test/`, `analysis_options.yaml`, the Gradle wrapper and `gradle.properties` of the package, and its dev
dependencies. `pubspec.yaml`: `publish_to: none`, version `0.0.11+immuch360`.

What differs from upstream, to apply again when a newer version is copied here (every change is marked `Immuch360`):

1. The files are read off the main thread (31 December 2026). Upstream read a share in `onNewIntent` and in
   `onAttachedToActivity`, and `FileDirectory.getDataColumn` copied the whole file into the cache there: a long video
   held the main thread until the system called the app "not responding" (Play clusters e9a6ba and e94ea3, builds 53 and
   61).
   - `android/.../ShareIntake.kt` (new, no Android type, tested by `ShareIntakeTest` of the app): each share is read on
     one thread, in order, and its media comes back on the main thread. `getInitialSharedMedia` answers once the share
     that started the app is read, whether or not it could be. Upstream also sent that first share to the stream when
     Dart listened already; it now comes one way only.
   - `ShareHandlerPlugin.kt`: `handleIntent` only looks at what the intent is; `mediaFromIntent` does the rest on that
     thread, on a copy of the intent.
   - The channel `com.shoutsocial.share_handler/reading` (new) says `reading`, `idle` and `unreadable`; the app listens
     to it in `lib/repositories/share_handler.repository.dart`.

2. A file that cannot be read is told (`unreadable`) and leaves the others of its share; upstream dropped the whole share
   without a word. A copy that fails leaves no half file in the cache (`copyShared`).

3. A document of the main storage (`com.android.externalstorage.documents`, a share from the system's Files app) is copied
   from its URI: upstream gave a path inside the app's own folder, where the file is not.

4. A shared file is copied under the last part of the name its sender gives (`sharedFileName`, 1 January 2027). Upstream
   took that name as a path: an app could have a file written outside the cache with `../`.

5. Each copy is in a folder of its own, `shared_to_app/<id>/<name>` in the cache (`copyShared`, 2 January 2027). Upstream
   wrote it into the cache itself, over a file of the same name shared before, and nothing could tell the copies from the
   other files of the cache: the app now deletes them once nothing reads them (`lib/services/shared_copies.service.dart`).
   A copy whose name has no extension is no longer made twice.
