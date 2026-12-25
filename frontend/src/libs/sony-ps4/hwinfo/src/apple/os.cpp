
#include "hwinfo_include_hwinfo/platform.h"

#ifdef HWINFO_APPLE

#include <string>

#include "hwinfo_include_hwinfo/os.h"
#include "hwinfo/utils/sysctl.h"

namespace hwinfo {

OS::OS() {
  _name = "macOS";

  _kernel = utils::getSysctlString("kern.ostype", "<unknown name> ");
  _kernel.pop_back();
  _kernel = _kernel + " " + utils::getSysctlString("kern.osrelease", "<unknown version> ");
  _kernel.pop_back();

  _version = utils::getSysctlString("kern.osproductversion", "<unknown> ");
  _version.pop_back();
  _version = _version + " (" + utils::getSysctlString("kern.osversion", "<unknown build> ");
  _version.pop_back();
  _version = _version + ")";

  const int byteorder = utils::getSysctlValue("hw.byteorder", 0);
  _bigEndian = (byteorder == 4321);
  _littleEndian = (byteorder == 1234);

  _64bit = true;
  _32bit = !_64bit;
}

}

#endif
