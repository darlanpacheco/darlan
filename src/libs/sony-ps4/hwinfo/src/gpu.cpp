
#include <hwinfo_include_hwinfo/gpu.h>

#include <string>

namespace hwinfo {

const std::string& GPU::vendor() const { return _vendor; }

const std::string& GPU::name() const { return _name; }

const std::string& GPU::driverVersion() const { return _driverVersion; }

int GPU::id() const { return _id; }

int64_t GPU::memory_Bytes() const { return _memory_Bytes; }

int64_t GPU::frequency_MHz() const { return _frequency_MHz; }

int GPU::num_cores() const { return _num_cores; }

const std::string& GPU::vendor_id() const { return _vendor_id; }

const std::string& GPU::device_id() const { return _device_id; }

}
