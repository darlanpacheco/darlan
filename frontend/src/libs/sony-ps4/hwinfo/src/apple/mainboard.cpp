
#include "hwinfo_include_hwinfo/platform.h"

#ifdef HWINFO_APPLE

#include <IOKit/IOKitLib.h>

#include "hwinfo_include_hwinfo/mainboard.h"

#ifndef kIOMainPortDefault
#define kIOMainPortDefault kIOMasterPortDefault
#endif

namespace hwinfo {

std::string get_mainboard_property(CFStringRef property_name) {
  auto platformExpert = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"));
  if (!platformExpert) {
    return "<unknown>";
  }

  auto propertyRef = IORegistryEntryCreateCFProperty(platformExpert, property_name, kCFAllocatorDefault, 0);

  IOObjectRelease(platformExpert);

  if (!propertyRef) {
    return "<unknown>";
  }

  std::string result;
  if (CFGetTypeID(propertyRef) == CFStringGetTypeID()) {
    auto stringRef = static_cast<CFStringRef>(propertyRef);
    auto length = CFStringGetLength(stringRef);
    auto maxSize = CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;

    auto buffer = std::string(maxSize, '\0');
    if (CFStringGetCString(stringRef, buffer.data(), maxSize, kCFStringEncodingUTF8)) {
      result = buffer.c_str();
    }
  }

  CFRelease(propertyRef);
  return result.empty() ? "<unknown>" : result;
}

MainBoard::MainBoard() {
  _vendor = "<unknown>";
  _name = "<unknown>";
  _version = "<unknown>";
  _serialNumber = get_mainboard_property(CFSTR(kIOPlatformSerialNumberKey));
}

}

#endif
