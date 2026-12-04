#include <glib.h>

#include "my_application.h"

int main(int argc, char** argv) {
  // Keep WebKitGTK off EGL: its accelerated compositing fights the
  // Flutter engines over the EGL display (eglMakeCurrent spam and
  // freezes), and a login page doesn't need compositing. Read by
  // WebKit at first-context creation, so process start is the place.
  g_setenv("WEBKIT_DISABLE_COMPOSITING_MODE", "1", TRUE);
  // Keep Flutter itself off Wayland: the GTK embedder's subsurface freezes
  // the window on a resize there (the app keeps running, the window never
  // draws again). XWayland is the path that works, and the theme reads the
  // accent from the stylesheet rather than from GTK, so nothing is lost.
  //
  // Only when an X display is actually there: a session with XWayland
  // switched off has no `DISPLAY`, and forcing a backend it cannot open
  // would keep the app from starting at all. An explicit GDK_BACKEND always
  // wins — `GDK_BACKEND=wayland` runs the native path.
  if (g_getenv("GDK_BACKEND") == NULL &&
      g_getenv("WAYLAND_DISPLAY") != NULL && g_getenv("DISPLAY") != NULL) {
    g_setenv("GDK_BACKEND", "x11", TRUE);
    g_print("NixieTube: Wayland disabled (GDK_BACKEND=x11)\n");
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
