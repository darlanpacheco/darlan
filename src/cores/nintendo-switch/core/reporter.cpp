#include "common/result.h"
#include "core/reporter.h"

namespace Core {

Reporter::Reporter(System& system_) : system(system_) {}

Reporter::~Reporter() = default;

void Reporter::SaveCrashReport(u64, Result, u64, u64, u64, u64, u64, u64, u64, u64, u64,
                               const std::array<u64, 31>&, const std::array<u64, 32>&, u32,
                               const std::string&, u32) const {}

void Reporter::SaveSvcBreakReport(u32, bool, u64, u64,
                                  const std::optional<std::vector<u8>>&) const {}

void Reporter::SaveUnimplementedFunctionReport(Service::HLERequestContext&, u32,
                                               const std::string&, const std::string&) const {}

void Reporter::SaveUnimplementedAppletReport(u32, u32, u32, u32, bool, u64,
                                             const std::vector<std::vector<u8>>&,
                                             const std::vector<std::vector<u8>>&) const {}

void Reporter::SavePlayReport(PlayReportType, u64, const std::vector<std::span<const u8>>&,
                              std::optional<u64>, std::optional<u128>) const {}

void Reporter::SaveErrorReport(u64, Result, const std::optional<std::string>&,
                               const std::optional<std::string>&) const {}

void Reporter::SaveFSAccessLog(std::string_view) const {}

void Reporter::SaveUserReport() const {}

void Reporter::ClearFSAccessLog() const {}

bool Reporter::IsReportingEnabled() const {
    return false;
}

} // namespace Core
