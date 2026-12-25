
#include <hwinfo_include_hwinfo/cpu.h>

#include <string>
#include <vector>

namespace hwinfo {

int CPU::id() const { return _id; }

const std::string& CPU::modelName() const { return _modelName; }

const std::string& CPU::vendor() const { return _vendor; }

int64_t CPU::L1CacheSize_Bytes() const { return _L1CacheSize_Bytes; }

int64_t CPU::L2CacheSize_Bytes() const { return _L2CacheSize_Bytes; }

int64_t CPU::L3CacheSize_Bytes() const { return _L3CacheSize_Bytes; }

int CPU::numPhysicalCores() const { return _numPhysicalCores; }

int CPU::numLogicalCores() const { return _numLogicalCores; }

int64_t CPU::maxClockSpeed_MHz() const { return _maxClockSpeed_MHz; }

int64_t CPU::regularClockSpeed_MHz() const { return _regularClockSpeed_MHz; }

const std::vector<std::string>& CPU::flags() const { return _flags; }

}
