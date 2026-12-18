// Immuch360 (patch 14): what the display of the app's window says of its scale, for the light transfer, whose page
// must be drawn pixel for pixel. WebKitGTK 4.1 is a GTK 3 port with integer scales only: at a fractional scale (1.25
// under sway or GNOME on Wayland) GTK gets 2, WebKit reports a devicePixelRatio of 2, the page finds whole pixels, and
// the compositor shrinks the window by 0.625. The app compares the output's current mode with the monitor's logical
// size times GTK's scale (lib/domain/services/light_send/light_send_rules.dart); on X11 a CRTC transform that is not
// the identity (xrandr --scale) means the same.

#include "display_scale.h"

#include <gtk/gtk.h>

#include <cstring>

#if defined(GDK_WINDOWING_WAYLAND) && defined(HAVE_WAYLAND_CLIENT)
#include <gdk/gdkwayland.h>
#include <wayland-client.h>
#endif

#if defined(GDK_WINDOWING_X11) && defined(HAVE_XRANDR)
#include <X11/extensions/Xrandr.h>
#include <gdk/gdkx.h>
#endif

namespace {

// The monitor of the app's window: the first visible window of the app, else the primary monitor, else the first
GdkMonitor* app_monitor(GdkDisplay* display) {
  GdkMonitor* monitor = nullptr;
  GList* windows = gtk_window_list_toplevels();
  for (GList* item = windows; item != nullptr && monitor == nullptr; item = item->next) {
    GtkWidget* widget = GTK_WIDGET(item->data);
    GdkWindow* window = gtk_widget_get_window(widget);
    if (window != nullptr && gtk_widget_get_visible(widget)) {
      monitor = gdk_display_get_monitor_at_window(display, window);
    }
  }
  g_list_free(windows);
  if (monitor == nullptr) {
    monitor = gdk_display_get_primary_monitor(display);
  }
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  return monitor;
}

#if defined(GDK_WINDOWING_WAYLAND) && defined(HAVE_WAYLAND_CLIENT)

// One wl_output of the compositor, bound on a queue of our own (GDK keeps its own listener on its proxies)
struct Output {
  wl_output* proxy = nullptr;
  uint32_t version = 0;
  int32_t x = 0;
  int32_t y = 0;
  int32_t mode_width = 0;
  int32_t mode_height = 0;
  bool has_mode = false;
  char* make = nullptr;
  char* model = nullptr;
};

struct Outputs {
  GPtrArray* list = nullptr;
};

void on_geometry(void* data, wl_output*, int32_t x, int32_t y, int32_t, int32_t, int32_t, const char* make,
                 const char* model, int32_t) {
  auto* output = static_cast<Output*>(data);
  output->x = x;
  output->y = y;
  g_free(output->make);
  g_free(output->model);
  output->make = g_strdup(make);
  output->model = g_strdup(model);
}

void on_mode(void* data, wl_output*, uint32_t flags, int32_t width, int32_t height, int32_t) {
  auto* output = static_cast<Output*>(data);
  if ((flags & WL_OUTPUT_MODE_CURRENT) != 0) {
    output->mode_width = width;
    output->mode_height = height;
    output->has_mode = true;
  }
}

void on_done(void*, wl_output*) {}

void on_scale(void*, wl_output*, int32_t) {}

const wl_output_listener output_listener = {on_geometry, on_mode, on_done, on_scale};

void on_global(void* data, wl_registry* registry, uint32_t name, const char* interface, uint32_t version) {
  if (strcmp(interface, wl_output_interface.name) != 0) {
    return;
  }
  auto* outputs = static_cast<Outputs*>(data);
  auto* output = new Output();
  // Version 3 at most: the events of version 4 (name, description) are never asked for
  output->version = version < 3 ? version : 3;
  output->proxy = static_cast<wl_output*>(wl_registry_bind(registry, name, &wl_output_interface, output->version));
  wl_output_add_listener(output->proxy, &output_listener, output);
  g_ptr_array_add(outputs->list, output);
}

void on_global_remove(void*, wl_registry*, uint32_t) {}

const wl_registry_listener registry_listener = {on_global, on_global_remove};

// The current mode of the output of [monitor], matched by its position, then by its make and model; false when none
bool wayland_mode(GdkDisplay* display, GdkMonitor* monitor, int* width, int* height) {
  wl_display* wayland = gdk_wayland_display_get_wl_display(display);
  if (wayland == nullptr) {
    return false;
  }
  wl_event_queue* queue = wl_display_create_queue(wayland);
  auto* wrapper = static_cast<wl_display*>(wl_proxy_create_wrapper(wayland));
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(wrapper), queue);
  wl_registry* registry = wl_display_get_registry(wrapper);
  Outputs outputs;
  outputs.list = g_ptr_array_new();
  wl_registry_add_listener(registry, &registry_listener, &outputs);
  // The globals, then the events of each output bound
  wl_display_roundtrip_queue(wayland, queue);
  wl_display_roundtrip_queue(wayland, queue);

  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  const char* make = gdk_monitor_get_manufacturer(monitor);
  const char* model = gdk_monitor_get_model(monitor);
  Output* found = nullptr;
  for (guint i = 0; i < outputs.list->len && found == nullptr; i++) {
    auto* output = static_cast<Output*>(g_ptr_array_index(outputs.list, i));
    if (output->has_mode && output->x == geometry.x && output->y == geometry.y) {
      found = output;
    }
  }
  for (guint i = 0; i < outputs.list->len && found == nullptr; i++) {
    auto* output = static_cast<Output*>(g_ptr_array_index(outputs.list, i));
    if (output->has_mode && g_strcmp0(output->make, make) == 0 && g_strcmp0(output->model, model) == 0) {
      found = output;
    }
  }
  if (found == nullptr && outputs.list->len == 1) {
    auto* only = static_cast<Output*>(g_ptr_array_index(outputs.list, 0));
    found = only->has_mode ? only : nullptr;
  }
  bool ok = found != nullptr;
  if (ok) {
    *width = found->mode_width;
    *height = found->mode_height;
  }

  for (guint i = 0; i < outputs.list->len; i++) {
    auto* output = static_cast<Output*>(g_ptr_array_index(outputs.list, i));
#ifdef WL_OUTPUT_RELEASE_SINCE_VERSION
    if (output->version >= WL_OUTPUT_RELEASE_SINCE_VERSION) {
      wl_output_release(output->proxy);
    } else {
      wl_output_destroy(output->proxy);
    }
#else
    wl_output_destroy(output->proxy);
#endif
    g_free(output->make);
    g_free(output->model);
    delete output;
  }
  g_ptr_array_free(outputs.list, TRUE);
  wl_registry_destroy(registry);
  wl_proxy_wrapper_destroy(wrapper);
  wl_event_queue_destroy(queue);
  return ok;
}

#endif

#if defined(GDK_WINDOWING_X11) && defined(HAVE_XRANDR)

// Whether the CRTC that shows [monitor] has a transform that is not the identity; -1 when it cannot be read
int x11_transform(GdkDisplay* display, GdkMonitor* monitor, int scale) {
  Display* xdisplay = gdk_x11_display_get_xdisplay(display);
  int event_base = 0;
  int error_base = 0;
  if (xdisplay == nullptr || !XRRQueryExtension(xdisplay, &event_base, &error_base)) {
    return -1;
  }
  XRRScreenResources* resources = XRRGetScreenResourcesCurrent(xdisplay, DefaultRootWindow(xdisplay));
  if (resources == nullptr) {
    return -1;
  }
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  int answer = -1;
  for (int i = 0; i < resources->ncrtc && answer < 0; i++) {
    XRRCrtcInfo* crtc = XRRGetCrtcInfo(xdisplay, resources, resources->crtcs[i]);
    if (crtc == nullptr) {
      continue;
    }
    if (crtc->mode != None && crtc->x == geometry.x * scale && crtc->y == geometry.y * scale) {
      XRRCrtcTransformAttributes* attributes = nullptr;
      if (XRRGetCrtcTransform(xdisplay, resources->crtcs[i], &attributes) && attributes != nullptr) {
        const XTransform& matrix = attributes->currentTransform;
        const XFixed one = 1 << 16;
        bool identity = matrix.matrix[0][0] == one && matrix.matrix[0][1] == 0 && matrix.matrix[0][2] == 0 &&
                        matrix.matrix[1][0] == 0 && matrix.matrix[1][1] == one && matrix.matrix[1][2] == 0 &&
                        matrix.matrix[2][0] == 0 && matrix.matrix[2][1] == 0 && matrix.matrix[2][2] == one;
        answer = identity ? 0 : 1;
        XFree(attributes);
      } else {
        answer = 0;
      }
    }
    XRRFreeCrtcInfo(crtc);
  }
  XRRFreeScreenResources(resources);
  return answer;
}

#endif

}  // namespace

FlValue* display_scale_reading() {
  FlValue* answer = fl_value_new_map();
  fl_value_set_string_take(answer, "system", fl_value_new_string("linux"));
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) {
    return answer;
  }
  GdkMonitor* monitor = app_monitor(display);
  if (monitor == nullptr) {
    return answer;
  }
  GdkRectangle geometry;
  gdk_monitor_get_geometry(monitor, &geometry);
  int scale = gdk_monitor_get_scale_factor(monitor);
  fl_value_set_string_take(answer, "logicalWidth", fl_value_new_int(geometry.width));
  fl_value_set_string_take(answer, "logicalHeight", fl_value_new_int(geometry.height));
  fl_value_set_string_take(answer, "scale", fl_value_new_int(scale));
#if defined(GDK_WINDOWING_WAYLAND)
  if (GDK_IS_WAYLAND_DISPLAY(display)) {
    fl_value_set_string_take(answer, "session", fl_value_new_string("wayland"));
#if defined(HAVE_WAYLAND_CLIENT)
    int width = 0;
    int height = 0;
    if (wayland_mode(display, monitor, &width, &height)) {
      fl_value_set_string_take(answer, "modeWidth", fl_value_new_int(width));
      fl_value_set_string_take(answer, "modeHeight", fl_value_new_int(height));
    }
#endif
    return answer;
  }
#endif
#if defined(GDK_WINDOWING_X11)
  if (GDK_IS_X11_DISPLAY(display)) {
    fl_value_set_string_take(answer, "session", fl_value_new_string("x11"));
#if defined(HAVE_XRANDR)
    int transform = x11_transform(display, monitor, scale);
    if (transform >= 0) {
      fl_value_set_string_take(answer, "transform", fl_value_new_bool(transform == 1));
    }
#endif
    return answer;
  }
#endif
  return answer;
}
