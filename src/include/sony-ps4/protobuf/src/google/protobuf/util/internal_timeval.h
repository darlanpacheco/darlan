

#ifndef GOOGLE_PROTOBUF_UTIL_INTERNAL_TIMEVAL_H__
#define GOOGLE_PROTOBUF_UTIL_INTERNAL_TIMEVAL_H__

#ifdef _MSC_VER
#ifdef _XBOX_ONE
struct timeval {
  int64_t tv_sec;
  int64_t tv_usec;
};
#else
#include <winsock2.h>
#endif
#else
#include <sys/time.h>
#endif

#endif
