
#include <hwinfo_include_hwinfo/mainboard.h>

namespace hwinfo {

const std::string& MainBoard::vendor() const { return _vendor; }

const std::string& MainBoard::name() const { return _name; }

const std::string& MainBoard::version() const { return _version; }

const std::string& MainBoard::serialNumber() const { return _serialNumber; }

}
