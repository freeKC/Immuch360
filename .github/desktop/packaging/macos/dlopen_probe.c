// SPDX-License-Identifier: MIT
// Copyright (c) 2026 FreeKC (Immuch360)
//
// dlopen_probe: opens a library as Immuch360 Desktop opens ONNX Runtime by dart:ffi (DynamicLibrary.open, that is
// dlopen with RTLD_NOW and RTLD_LOCAL in lib/desktop/ai/ort/ort_session.dart), then asks ONNX Runtime its version
// through OrtGetApiBase. mac_sign.py probe signs it as the app is signed (Developer ID, hardened runtime, the
// entitlements of the app) to show on the runner what library validation lets the app load. It first says whether the
// kernel requires library validation of this process (CS_REQUIRE_LV and CS_FORCED_LV of the flags csops gives).
//
//   dlopen_probe LIBRARY
//
// Prints the kernel's flags, then "loaded" and the version, or what dlopen answered. Exit codes: 0 loaded, 1 refused, 2 bad arguments, 3
// loaded but not ONNX Runtime.
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/types.h>
#include <unistd.h>

// The code signing flags of a process (sys/codesign.h and kern/cs_blobs.h of xnu, not in the SDK)
int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define CS_OPS_STATUS 0
#define CS_FORCED_LV 0x00000010
#define CS_REQUIRE_LV 0x00002000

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
  uint32_t flags = 0;
  if (csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) == 0) {
    printf("library validation required by the kernel: %s (flags 0x%08x)\n",
           (flags & (CS_REQUIRE_LV | CS_FORCED_LV)) != 0 ? "yes" : "no", flags);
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
