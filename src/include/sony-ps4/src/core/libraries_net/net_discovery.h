
#pragma once

#include <atomic>
#include <stop_token>
#include <string>
#include <thread>

#include "core/net/host_net.h"

namespace Libraries::Net {

class DiscoveryResponder {
public:
    static DiscoveryResponder& Instance();

    void Start();

private:
    DiscoveryResponder() = default;
    ~DiscoveryResponder();
    DiscoveryResponder(const DiscoveryResponder&) = delete;
    DiscoveryResponder& operator=(const DiscoveryResponder&) = delete;

    void Run(std::stop_token stop);
    std::string BuildResponse() const;

    std::atomic<bool> m_started{false};
    Core::Net::Host::WakeHandle m_wake;
    std::jthread m_thread;
};

}
