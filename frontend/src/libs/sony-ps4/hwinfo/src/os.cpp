
#include "hwinfo_include_hwinfo/os.h"

#include <string>

namespace hwinfo {

std::string OS::name() const { return _name; }

std::string OS::version() const { return _version; }

std::string OS::kernel() const { return _kernel; }

bool OS::is32bit() const { return _32bit; }

bool OS::is64bit() const { return _64bit; }

bool OS::isBigEndian() const { return _bigEndian; }

bool OS::isLittleEndian() const { return _littleEndian; }

}
