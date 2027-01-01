#include <stdio.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <time.h>
#include <signal.h>
#ifndef _WIN32
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#endif
#define GLFW_INCLUDE_VULKAN
#include "glfw/glfw3.h"
#include "miniaudio/miniaudio.h"
#include "libretro/libretro.h"
