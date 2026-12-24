
#include <hwinfo_include_hwinfo/platform.h>

#include <cstdint>

#ifdef HWINFO_APPLE

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOBSD.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOMedia.h>
#include <hwinfo_include_hwinfo/disk.h>
#include <sys/mount.h>
#include <sys/stat.h>

#include <string>
#include <unordered_map>

namespace hwinfo {

static const mach_port_t hc_IOMasterPortDefault = 0;

std::string cf_to_std(CFStringRef cfString) {
  if (cfString == nullptr) {
    return "<unknown>";
  }

  CFIndex length = CFStringGetLength(cfString);
  CFIndex maxSize = CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;

  auto out = std::string(maxSize, '\0');

  auto success = CFStringGetCString(cfString, const_cast<char*>(out.data()), maxSize, kCFStringEncodingUTF8);

  if (!success) {
    return "<unknown>";
  }

  out.resize(strlen(out.c_str()));
  return out;
}

template <typename NumberType>
NumberType cf_to_std(CFNumberRef raw, CFNumberType cfNumberEnum) {
  if (raw == nullptr) {
    return NumberType();
  }

  NumberType out;
  CFNumberGetValue(raw, cfNumberEnum, &out);

  return out;
}

int64_t cf_to_std(CFNumberRef raw) { return cf_to_std<int64_t>(raw, kCFNumberSInt64Type); }

template <typename ReturnType, typename CFType>
ReturnType getIORegistryProperty(io_object_t service, CFStringRef key) {
  auto raw = static_cast<CFType>(IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0));

  ReturnType out = cf_to_std(raw);

  if (raw) {
    CFRelease(raw);
  };

  return out;
}

std::string parseBaseDiskName(const std::string& bsdName) {
  if (bsdName.rfind("disk", 0) == 0) {
    size_t pos = 4;
    while (pos < bsdName.size() && std::isdigit(static_cast<unsigned char>(bsdName[pos]))) {
      pos++;
    }
    return bsdName.substr(0, pos);
  }
  return bsdName;
}

std::unordered_map<std::string, std::string> getBSDToMountPointMapping() {
  std::unordered_map<std::string, std::string> mountMap;
  std::unordered_map<std::string, std::string> baseDiskToPartition;

  int mountCount = getfsstat(nullptr, 0, MNT_NOWAIT);
  if (mountCount <= 0) {
    return mountMap;
  }

  std::vector<struct statfs> mountInfo(mountCount);
  if (getfsstat(mountInfo.data(), mountCount * sizeof(struct statfs), MNT_NOWAIT) == -1) {
    return mountMap;
  }

  for (const auto& entry : mountInfo) {
    std::string fullBSDName = entry.f_mntfromname;
    std::string mountPath = entry.f_mntonname;

    if (fullBSDName.rfind("/dev/", 0) == 0) {
      fullBSDName.erase(0, 5);
    }

    std::string baseDisk = parseBaseDiskName(fullBSDName);

    mountMap[fullBSDName] = mountPath;

    if (baseDiskToPartition.find(baseDisk) == baseDiskToPartition.end()) {
      baseDiskToPartition[baseDisk] = fullBSDName;
    }
  }

  for (const auto& [disk, partition] : baseDiskToPartition) {
    auto it = mountMap.find(partition);
    if (it != mountMap.end()) {
      mountMap[disk] = it->second;
    }
  }

  return mountMap;
}

uint64_t getFreeDiskSpace(const std::string& mountPoint) {
  struct statfs fsStats;

  if (statfs(mountPoint.c_str(), &fsStats) == 0) {
    uint64_t freeSpace = static_cast<uint64_t>(fsStats.f_bavail) * fsStats.f_bsize;
    return freeSpace;
  } else {
    return static_cast<uint64_t>(-1);
  }
}

std::vector<Disk> getAllDisks() {
  std::vector<Disk> disks;

  auto mountMap = getBSDToMountPointMapping();

  CFMutableDictionaryRef matchingDict = IOServiceMatching(kIOMediaClass);
  CFDictionaryAddValue(matchingDict, CFSTR(kIOMediaWholeKey), kCFBooleanTrue);

  io_iterator_t iter;
  if (IOServiceGetMatchingServices(0, matchingDict, &iter) == KERN_SUCCESS) {
    int i_disk = 0;
    while (true) {
      auto service = IOIteratorNext(iter);
      if (service == 0) {
        break;
      }

      Disk disk;
      disk._id = i_disk;

      std::string bsdName = getIORegistryProperty<std::string, CFStringRef>(service, CFSTR(kIOBSDNameKey));

      char model[128];
      if (IORegistryEntryGetName(service, model) != KERN_SUCCESS) {
        disk._model = "<unknown>";
      } else {
        disk._model = model;
      }

      if (disk._model.find("APPLE") != std::string::npos || disk._model.find("Apple") != std::string::npos) {
        disk._vendor = "Apple";
      } else {
        disk._vendor = "<unknown>";
      }

      disk._serialNumber = getIORegistryProperty<std::string, CFStringRef>(service, CFSTR(kIOMediaUUIDKey));

      disk._size_Bytes = getIORegistryProperty<int64_t, CFNumberRef>(service, CFSTR(kIOMediaSizeKey));

      if (!bsdName.empty()) {
        if (auto it = mountMap.find(bsdName); it != mountMap.end()) {
          const std::string& mountPoint = it->second;
          disk._free_size_Bytes = getFreeDiskSpace(mountPoint);

          disk._volumes.push_back(mountPoint);
        }
      }

      disks.push_back(std::move(disk));

      IOObjectRelease(service);

      i_disk++;
    }
    IOObjectRelease(iter);
  }
  return disks;
}

}

#endif
