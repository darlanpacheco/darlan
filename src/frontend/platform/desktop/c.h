#include <stdio.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <dirent.h>
#include <sys/stat.h>
#include <time.h>
#ifndef _WIN32
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#endif
#define GLFW_INCLUDE_VULKAN
#include "glfw/glfw3.h"
#include "miniaudio/miniaudio.h"
#include "stb/stb_image.h"
#include "libretro/libretro.h"
