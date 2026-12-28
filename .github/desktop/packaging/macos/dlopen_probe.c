// SPDX-License-Identifier: MIT
// Copyright (c) 2026 FreeKC (Immuch360)
//
// dlopen_probe: opens a library as Immuch360 Desktop opens ONNX Runtime by dart:ffi (DynamicLibrary.open, that is
// dlopen with RTLD_NOW and RTLD_LOCAL in lib/desktop/ai/ort/ort_session.dart), then asks ONNX Runtime its version
// through OrtGetApiBase. mac_sign.py probe signs it as the app is signed (Developer ID, hardened runtime, the
// entitlements of the app) to show on the runner what library validation lets the app load.
//
//   dlopen_probe LIBRARY
//
// Prints "loaded" and the version, or what dlopen answered. Exit codes: 0 loaded, 1 refused, 2 bad arguments, 3
// loaded but not ONNX Runtime.
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

// The two first members of OrtApiBase in onnxruntime_c_api.h
typedef struct {
  const void *(*GetApi)(uint32_t version);
  const char *(*GetVersionString)(void);
} ApiBase;

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: dlopen_probe LIBRARY\n");
    return 2;
  }
  void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (library == NULL) {
    printf("refused: %s\n", dlerror());
    return 1;
  }
  const ApiBase *(*get_base)(void) = (const ApiBase *(*)(void))dlsym(library, "OrtGetApiBase");
  if (get_base == NULL || get_base() == NULL) {
    printf("loaded, but no OrtGetApiBase: %s\n", argv[1]);
    return 3;
  }
  printf("loaded: ONNX Runtime %s\n", get_base()->GetVersionString());
  return 0;
}
