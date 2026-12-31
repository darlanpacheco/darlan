

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_ns/download_task_interface.h"

namespace Service::NS {

IDownloadTaskInterface::IDownloadTaskInterface(Core::System& system_)
    : ServiceFramework{system_, "IDownloadTaskInterface"} {
    static const FunctionInfo functions[] = {
        {701, nullptr, "ClearTaskStatusList"},
        {702, nullptr, "RequestDownloadTaskList"},
        {703, nullptr, "RequestEnsureDownloadTask"},
        {704, nullptr, "ListDownloadTaskStatus"},
        {705, nullptr, "RequestDownloadTaskListData"},
        {706, nullptr, "TryCommitCurrentApplicationDownloadTask"},
        {707, D<&IDownloadTaskInterface::EnableAutoCommit>, "EnableAutoCommit"},
        {708, D<&IDownloadTaskInterface::DisableAutoCommit>, "DisableAutoCommit"},
        {709, nullptr, "TriggerDynamicCommitEvent"},
    };

    RegisterHandlers(functions);
}

IDownloadTaskInterface::~IDownloadTaskInterface() = default;

Result IDownloadTaskInterface::EnableAutoCommit() {
    LOG_WARNING(Service_NS, "(STUBBED) called");
    R_SUCCEED();
}
Result IDownloadTaskInterface::DisableAutoCommit() {
    LOG_WARNING(Service_NS, "(STUBBED) called");
    R_SUCCEED();
}

}
