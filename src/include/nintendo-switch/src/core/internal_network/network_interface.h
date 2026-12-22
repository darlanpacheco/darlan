

#pragma once

#include <optional>
#include <string>
#include <vector>

#include <netinet/in.h>

namespace Network {

enum class HostAdapterKind { Wifi, Ethernet };

struct NetworkInterface {
    std::string name;
    struct in_addr ip_address;
    struct in_addr subnet_mask;
    struct in_addr gateway;
    HostAdapterKind kind{HostAdapterKind::Ethernet};
};

std::vector<NetworkInterface> GetAvailableNetworkInterfaces();
std::optional<NetworkInterface> GetSelectedNetworkInterface();
void SelectFirstNetworkInterface();

struct HostAdapter {
    in_addr ip_address;
    in_addr subnet_mask;
    in_addr gateway;
    std::string name;
    HostAdapterKind kind;
};

}
