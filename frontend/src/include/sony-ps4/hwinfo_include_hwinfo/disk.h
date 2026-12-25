
#pragma once

#include <hwinfo_include_hwinfo/platform.h>

#include <cstdint>
#include <string>
#include <vector>

namespace hwinfo {

const unsigned short block_size = 512;

class HWINFO_API Disk {
  friend std::vector<Disk> getAllDisks();

 public:
  ~Disk() = default;

  HWI_NODISCARD const std::string& vendor() const;
  HWI_NODISCARD const std::string& model() const;
  HWI_NODISCARD const std::string& serialNumber() const;
  HWI_NODISCARD int64_t size_Bytes() const;
  HWI_NODISCARD int64_t free_size_Bytes() const;
  HWI_NODISCARD const std::vector<std::string>& volumes() const;
  HWI_NODISCARD int id() const;

 private:
  Disk() = default;

  std::string _vendor;
  std::string _model;
  std::string _serialNumber;
  int64_t _size_Bytes{-1};
  int64_t _free_size_Bytes{-1};
  std::vector<std::string> _volumes;
  int _id{-1};
};

std::vector<Disk> getAllDisks();

}
