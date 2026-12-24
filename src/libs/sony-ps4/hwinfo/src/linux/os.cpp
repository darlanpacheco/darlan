
#include "hwinfo_include_hwinfo/platform.h"

#ifdef HWINFO_UNIX

#include <sys/stat.h>
#include <sys/utsname.h>

#include <fstream>
#include <string>

#include "hwinfo_include_hwinfo/os.h"
#include "hwinfo_include_hwinfo/utils/stringutils.h"

namespace hwinfo {

OS::OS() {
  {
    std::string line;
    std::ifstream stream("/etc/os-release");
    if (!stream) {
      _name = "Linux";
      _version = "<unknown>";
    }
    while (std::getline(stream, line)) {
      if (utils::starts_with(line, "PRETTY_NAME")) {
        line = line.substr(line.find('=') + 1, line.length());
        _name = {line.begin() + 1, line.end() - 1};
      }
      if (utils::starts_with(line, "VERSION=")) {
        line = line.substr(line.find('=') + 1, line.length());
        _version = {line.begin() + 1, line.end() - 1};
      }
    }
    stream.close();
  }
  {
    static utsname info;
    if (uname(&info) == 0) {
      _kernel = info.release;
    } else {
      _kernel = "<unknown>";
    }
  }
  {
    struct stat buffer {};
    _64bit = stat("/lib64/ld-linux-x86-64.so.2", &buffer) == 0;
    _32bit = !_64bit;
  }
  {
    char16_t dummy = 0x0102;
    _bigEndian = ((char*)&dummy)[0] == 0x01;
    _littleEndian = ((char*)&dummy)[0] == 0x02;
  }
}

}

#endif
