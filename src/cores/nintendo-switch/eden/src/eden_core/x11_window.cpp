#include <X11/Xlib.h>

void* eden_x11_open(unsigned int width, unsigned int height, unsigned long* window) {
    Display* display = XOpenDisplay(nullptr);
    if (display == nullptr) {
        return nullptr;
    }
    const int screen = DefaultScreen(display);
    *window = XCreateSimpleWindow(display, RootWindow(display, screen), 0, 0, width, height, 0, 0, 0);
    XFlush(display);
    return display;
}

void eden_x11_close(void* display, unsigned long window) {
    if (display != nullptr) {
        XDestroyWindow(static_cast<Display*>(display), window);
        XCloseDisplay(static_cast<Display*>(display));
    }
}
