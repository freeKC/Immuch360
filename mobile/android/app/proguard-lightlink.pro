# The light transfer (build.gradle, IMMUCH360_LIGHT_LINK): libvorqalux_rx resolves its JNI functions by the names of
# com.vorqalux.sdk.internal.RxNative (Java_com_vorqalux_sdk_internal_RxNative_*), so the class and its native methods
# keep their names
-keep class com.vorqalux.sdk.internal.RxNative {
  native <methods>;
}
