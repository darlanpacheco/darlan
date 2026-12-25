
#include <hwinfo_include_hwinfo/platform.h>

#ifdef HWINFO_UNIX

#include <unistd.h>

#include <chrono>
#include <cmath>
#include <fstream>
#include <map>
#include <string>
#include <thread>
#include <vector>

#include "hwinfo_include_hwinfo/cpu.h"
#include "hwinfo_include_hwinfo/utils/filesystem.h"
#include "hwinfo_include_hwinfo/utils/stringutils.h"

namespace hwinfo {

int64_t getMaxClockSpeed_MHz(const int& core_id) {
  int64_t Hz = filesystem::get_specs_by_file_path("/sys/devices/system/cpu/cpu" + std::to_string(core_id) +
                                                  "/cpufreq/scaling_max_freq");
  if (Hz > -1) {
    return Hz / 1000;
  }

  return -1;
}

int64_t getRegularClockSpeed_MHz(const int& core_id) {
  int64_t Hz = filesystem::get_specs_by_file_path("/sys/devices/system/cpu/cpu" + std::to_string(core_id) +
                                                  "/cpufreq/base_frequency");
  if (Hz > -1) {
    return Hz / 1000;
  }

  return -1;
}

int64_t getMinClockSpeed_MHz(const int& core_id) {
  int64_t Hz = filesystem::get_specs_by_file_path("/sys/devices/system/cpu/cpu" + std::to_string(core_id) +
                                                  "/cpufreq/scaling_min_freq");
  if (Hz > -1) {
    return Hz / 1000;
  }

  return -1;
}

std::vector<int64_t> CPU::currentClockSpeed_MHz() const {
  std::vector<int64_t> res;
  res.reserve(numLogicalCores());
  for (int core_id = 0; ; ++core_id) {
    int64_t frequency_Hz = filesystem::get_specs_by_file_path("/sys/devices/system/cpu/cpu" + std::to_string(core_id) +
                                                              "/cpufreq/scaling_cur_freq");
    if (frequency_Hz == -1) {
      break;
    }
    res.push_back(frequency_Hz / 1000);
  }

  return res;
}

double CPU::currentUtilisation() const {
  init_jiffies();
  static Jiffies last = Jiffies();

  Jiffies current = filesystem::get_jiffies(0);

  auto total_over_period = static_cast<double>(current.all - last.all);
  auto work_over_period = static_cast<double>(current.working - last.working);

  last = current;

  const double utilization = work_over_period / total_over_period;
  if (utilization < 0 || utilization > 1 || std::isnan(utilization)) {
    return -1.0;
  }
  return utilization;
}

double CPU::threadUtilisation(int thread_index) const {
  init_jiffies();
  static std::vector<Jiffies> last(0);
  if (last.empty()) {
    last.resize(_numLogicalCores);
  }

  Jiffies current = filesystem::get_jiffies(thread_index + 1);

  auto total_over_period = static_cast<double>(current.all - last[thread_index].all);
  auto work_over_period = static_cast<double>(current.working - last[thread_index].working);

  last[thread_index] = current;

  const double percentage = work_over_period / total_over_period;
  if (percentage < 0 || percentage > 100 || std::isnan(percentage)) {
    return -1.0;
  }
  return percentage;
}

std::vector<double> CPU::threadsUtilisation() const {
  std::vector<double> thread_utility(CPU::_numLogicalCores);
  for (int thread_idx = 0; thread_idx < CPU::_numLogicalCores; ++thread_idx) {
    thread_utility[thread_idx] = threadUtilisation(thread_idx);
  }
  return thread_utility;
}

void CPU::init_jiffies() const {
  if (!_jiffies_initialized) {
    std::this_thread::sleep_for(std::chrono::duration<double>(1));
    _jiffies_initialized = true;
  }
}










std::vector<CPU> getAllCPUs() {
  std::vector<CPU> cpus;

  std::ifstream cpuinfo("/proc/cpuinfo");
  if (!cpuinfo.is_open()) {
    return {};
  }
  std::string file((std::istreambuf_iterator<char>(cpuinfo)), (std::istreambuf_iterator<char>()));
  cpuinfo.close();
  auto cpu_blocks_string = utils::split(file, "\n\n");
  std::map<const std::string, const std::string> cpu_block;
  int physical_id = -1;
  bool next_add = false;
  for (const auto& block : cpu_blocks_string) {
    CPU cpu;
    auto lines = utils::split(block, '\n');
    for (auto& line : lines) {
      auto line_pairs = utils::split(line, ":");
      if (line_pairs.size() < 2) {
        continue;
      }
      auto name = line_pairs[0];
      auto value = line_pairs[1];
      utils::strip(name);
      utils::strip(value);
      if (name == "vendor_id") {
        cpu._vendor = value;
      } else if (name == "model name") {
        cpu._modelName = value;
      } else if (name == "cache size") {
        cpu._L3CacheSize_Bytes = std::stoi(utils::split(value, " ")[0]) * 1024;
      } else if (name == "siblings") {
        cpu._numLogicalCores = std::stoi(value);
      } else if (name == "cpu cores") {
        cpu._numPhysicalCores = std::stoi(value);
      } else if (name == "flags") {
        cpu._flags = utils::split(value, " ");
      } else if (name == "physical id") {
        int tmp_phys_id = std::stoi(value);
        if (physical_id == tmp_phys_id) {
          continue;
        }
        cpu._id = tmp_phys_id;
        next_add = true;
      }
    }
    if (next_add) {
      cpu._maxClockSpeed_MHz = getMaxClockSpeed_MHz(cpu._id);
      cpu._regularClockSpeed_MHz = getRegularClockSpeed_MHz(cpu._id);
      next_add = false;
      physical_id++;
      cpus.push_back(std::move(cpu));
    }
  }
  return cpus;
}

}

#endif
