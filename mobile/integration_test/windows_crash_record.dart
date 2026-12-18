// What a built app under `flutter test -d windows` leaves when it dies: its standard error in a file, and a crash
// dump. The tool reads the output of the app it starts and shows none of it, so a native message before the app dies
// (a C runtime abort, an assertion of a plugin) was lost; and the runner starts every step with the error mode
// SEM_NOGPFAULTERRORBOX, which the app inherits and which keeps Windows Error Reporting away from its crash, so no
// dump was written either (checked on windows-2022: none from a crash with the mode the step gives, one once the mode
// is cleared). Desktop run 50069563010, attempt 1: the app left 0.4 s after the start of the Spatial passes test,
// after "media_kit: NativeReferenceHolder: Located", without a word. The workflow names the file in
// IMMUCH360_STDERR_FILE, asks Windows Error Reporting for a dump of immuch360.exe, and keeps both when the test fails.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _IobNative = Pointer<Void> Function(Uint32 index);
typedef _Iob = Pointer<Void> Function(int index);
typedef _ReopenNative = Pointer<Void> Function(Pointer<Utf16> path, Pointer<Utf16> mode, Pointer<Void> stream);
typedef _Reopen = Pointer<Void> Function(Pointer<Utf16> path, Pointer<Utf16> mode, Pointer<Void> stream);
typedef _BufferNative = Int32 Function(Pointer<Void> stream, Pointer<Void> buffer, Int32 mode, IntPtr size);
typedef _Buffer = int Function(Pointer<Void> stream, Pointer<Void> buffer, int mode, int size);
typedef _PutNative = Int32 Function(Pointer<Utf16> text, Pointer<Void> stream);
typedef _Put = int Function(Pointer<Utf16> text, Pointer<Void> stream);
typedef _ModeNative = Uint32 Function(Uint32 mode);
typedef _Mode = int Function(int mode);
typedef _GetModeNative = Uint32 Function();
typedef _GetMode = int Function();

/// SEM_NOGPFAULTERRORBOX: no Windows Error Reporting for a crash of the process
const _noFaultReport = 0x0002;

/// On Windows, with IMMUCH360_STDERR_FILE: the error mode of this process without SEM_NOGPFAULTERRORBOX, so that
/// Windows Error Reporting writes the dump the workflow asks for if the app crashes; and the standard error of the C
/// runtimes this process loaded (the debug one of the app and its plugins, the release one of libmpv and the other
/// libraries) appended to that file, unbuffered so that the last line before a crash is in it. Elsewhere, or without
/// the variable, nothing. Never fails the test: what could not be done is printed.
void keepCrashRecord() {
  final path = Platform.environment['IMMUCH360_STDERR_FILE'];
  if (!Platform.isWindows || path == null || path.isEmpty) {
    return;
  }
  File(path).parent.createSync(recursive: true);
  try {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final mode = kernel.lookupFunction<_GetModeNative, _GetMode>('GetErrorMode')();
    final reported = mode & ~_noFaultReport;
    kernel.lookupFunction<_ModeNative, _Mode>('SetErrorMode')(reported);
    // ignore: avoid_print
    print('error mode 0x${mode.toRadixString(16)}, now 0x${reported.toRadixString(16)}: a crash is reported');
  } catch (error) {
    // ignore: avoid_print
    print('error mode not changed ($error)');
  }
  for (final name in const ['ucrtbased.dll', 'ucrtbase.dll']) {
    final DynamicLibrary runtime;
    try {
      runtime = DynamicLibrary.open(name);
    } on ArgumentError {
      continue;
    }
    try {
      final iob = runtime.lookupFunction<_IobNative, _Iob>('__acrt_iob_func');
      final reopen = runtime.lookupFunction<_ReopenNative, _Reopen>('_wfreopen');
      final buffer = runtime.lookupFunction<_BufferNative, _Buffer>('setvbuf');
      final put = runtime.lookupFunction<_PutNative, _Put>('fputws');
      using((arena) {
        final stream = reopen(path.toNativeUtf16(allocator: arena), 'a'.toNativeUtf16(allocator: arena), iob(2));
        if (stream == nullptr) {
          // ignore: avoid_print
          print('stderr of $name: not reopened in $path');
          return;
        }
        // _IONBF: every write goes to the file at once
        buffer(stream, nullptr, 4, 0);
        // The first line, through the runtime itself: the file shows that its standard error reaches it
        put('$name: the standard error of the app from here on\n'.toNativeUtf16(allocator: arena), stream);
        // ignore: avoid_print
        print('stderr of $name: kept in $path');
      });
    } catch (error) {
      // ignore: avoid_print
      print('stderr of $name: not kept ($error)');
    }
  }
}
