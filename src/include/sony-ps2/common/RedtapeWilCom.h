
#pragma once

#ifdef _WIN32

#include "common/RedtapeWindows.h"

#ifdef __clang__
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-but-set-variable"
#endif

#include <wil/com.h>

#ifdef __clang__
#pragma clang diagnostic pop
#endif

#endif