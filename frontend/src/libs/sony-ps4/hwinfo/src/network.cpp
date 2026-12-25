
#include <hwinfo_include_hwinfo/network.h>
namespace hwinfo {

const std::string& Network::interfaceIndex() const { return _index; }

const std::string& Network::description() const { return _description; }

const std::string& Network::mac() const { return _mac; }

const std::string& Network::ip4() const { return _ip4; }

const std::string& Network::ip6() const { return _ip6; }

}
