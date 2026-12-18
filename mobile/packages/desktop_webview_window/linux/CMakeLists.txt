cmake_minimum_required(VERSION 3.10)
set(PROJECT_NAME "desktop_webview_window")
project(${PROJECT_NAME} LANGUAGES CXX)

# This value is used when generating builds using this plugin, so it must
# not be changed
set(PLUGIN_NAME "desktop_webview_window_plugin")

find_package(PkgConfig REQUIRED)
pkg_check_modules(WebKit IMPORTED_TARGET webkit2gtk-4.1) 
if (NOT WebKit_FOUND)
  pkg_check_modules(WebKit REQUIRED IMPORTED_TARGET webkit2gtk-4.0)  # for backward compatibility
endif ()

pkg_check_modules(LibSoup REQUIRED IMPORTED_TARGET libsoup-3.0)
if (NOT LibSoup_FOUND)
  pkg_check_modules(LibSoup REQUIRED IMPORTED_TARGET libsoup-2.4)
endif()

# Immuch360 (patch 14): the display scale for the light transfer (display_scale.cc); both libraries come with GTK 3,
# and without one of them the plugin builds and answers without what it would read
pkg_check_modules(WaylandClient IMPORTED_TARGET wayland-client)
pkg_check_modules(Xrandr IMPORTED_TARGET xrandr)


add_library(${PLUGIN_NAME} SHARED
        "desktop_webview_window_plugin.cc"
        webview_window.cc
        webview_window.h
        message_channel_plugin.h
        message_channel_plugin.cc
        display_scale.h
        display_scale.cc
        )
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES
        CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(${PLUGIN_NAME} INTERFACE
        "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::WebKit)
if (WaylandClient_FOUND)
  target_compile_definitions(${PLUGIN_NAME} PRIVATE HAVE_WAYLAND_CLIENT)
  target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::WaylandClient)
endif ()
if (Xrandr_FOUND)
  target_compile_definitions(${PLUGIN_NAME} PRIVATE HAVE_XRANDR)
  target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::Xrandr)
endif ()

# List of absolute paths to libraries that should be bundled with the plugin
set(desktop_webview_window_bundled_libraries
        ""
        PARENT_SCOPE
        )
