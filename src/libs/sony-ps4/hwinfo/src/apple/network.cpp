#include <hwinfo_include_hwinfo/platform.h>

#ifdef HWINFO_APPLE
#include <hwinfo_include_hwinfo/network.h>

#include <vector>
namespace hwinfo {
std::vector<Network> getAllNetworks() {
  std::vector<Network> networks;
  return networks;
}
}

#endif
