
#include <hwinfo_include_hwinfo/disk.h>

namespace hwinfo {

const std::string& Disk::vendor() const { return _vendor; }

const std::string& Disk::model() const { return _model; }

const std::string& Disk::serialNumber() const { return _serialNumber; }

int64_t Disk::size_Bytes() const { return _size_Bytes; }

int64_t Disk::free_size_Bytes() const { return _free_size_Bytes; }

int Disk::id() const { return _id; }

const std::vector<std::string>& Disk::volumes() const { return _volumes; }

}
