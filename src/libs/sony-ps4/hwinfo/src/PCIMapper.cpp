
#include <hwinfo_include_hwinfo/utils/PCIMapper.h>

#ifdef HWINFO_UNIX

#include <hwinfo_include_hwinfo/utils/pci.ids.h>
#include <hwinfo_include_hwinfo/utils/stringutils.h>

#include <sstream>

namespace hwinfo {

PCIDevice::PCIDevice(std::string d_id, std::string d_name)
    : device_id(std::move(d_id)), device_name(std::move(d_name)) {}

PCIVendor::PCIVendor(std::string v_id, std::string v_name)
    : vendor_id(std::move(v_id)), vendor_name(std::move(v_name)) {}

const PCIDevice& PCIVendor::operator[](const std::string& device_id) const {
  std::string d_id =
      utils::starts_with(device_id, "0x") ? std::string(device_id.begin() + 2, device_id.end()) : device_id;
  if (devices.find(d_id) == devices.end()) {
    return _invalid_device;
  }
  return devices.at(d_id);
}

PCIMapper::PCIMapper() {
  std::stringstream s_pciid(get_pci_ids());
  PCIVendor* current_vendor = nullptr;
  PCIDevice* current_device = nullptr;
  while (true) {
    std::string line;
    if (!std::getline(s_pciid, line)) {
      break;
    }
    if (utils::starts_with(line, "#") || utils::starts_with(line, "\n") || line.empty()) {
      continue;
    }
    if (utils::starts_with(line, "\t\t")) {
      utils::strip(line);
      auto split_line = utils::split(line, "  ");
      if (split_line.size() != 2 || current_device == nullptr) {
        continue;
      }
      current_device->subsystems.insert({split_line[0], split_line[1]});
    } else if (utils::starts_with(line, "\t")) {
      utils::strip(line);
      auto split_line = utils::split(line, "  ");
      if (split_line.size() != 2 || current_vendor == nullptr) {
        continue;
      }
      current_vendor->devices.insert({split_line[0], {split_line[0], split_line[1]}});
      current_device = &current_vendor->devices.at(split_line[0]);
    } else {
      utils::strip(line);
      auto split_line = utils::split(line, "  ");
      if (split_line.size() != 2) {
        continue;
      }
      _vendors.insert({split_line[0], {split_line[0], split_line[1]}});
      current_vendor = &_vendors.at(split_line[0]);
    }
  }
}

const PCIVendor& PCIMapper::vendor_from_id(const std::string& vendor_id) const {
  std::string v_id =
      utils::starts_with(vendor_id, "0x") ? std::string(vendor_id.begin() + 2, vendor_id.end()) : vendor_id;
  if (_vendors.find(v_id) == _vendors.end()) {
    return _invalid_vendor;
  }
  return _vendors.at(v_id);
}

const PCIVendor& PCIMapper::operator[](const std::string& vendor_id) const { return vendor_from_id(vendor_id); }

PCIMapper PCI::getMapper() {
  const auto getenv = [](const char* name) -> std::string {

#ifdef _MSC_VER
    char* value;
    size_t size;
    _dupenv_s(&value, &size, name);
    std::string ret(value);
    free(value);
#else
    std::string ret(std::getenv(name));
#endif
    return ret;
  };

  static std::string path = getenv("HOME");
  static PCIMapper mapper;
  return mapper;
}

}

#endif
