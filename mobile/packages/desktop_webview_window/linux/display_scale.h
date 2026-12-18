// Immuch360 (patch 14): what the display of the app's window says of its scale, for the light transfer (see
// display_scale.cc).
#ifndef DESKTOP_WEBVIEW_WINDOW_LINUX_DISPLAY_SCALE_H_
#define DESKTOP_WEBVIEW_WINDOW_LINUX_DISPLAY_SCALE_H_

#include <flutter_linux/flutter_linux.h>

// A map: system "linux", session "wayland" or "x11", the monitor's logical size and GDK's integer scale, and the
// output's current mode in pixels (Wayland) or whether its CRTC has a transform that is not the identity (X11)
FlValue* display_scale_reading();

#endif  // DESKTOP_WEBVIEW_WINDOW_LINUX_DISPLAY_SCALE_H_
