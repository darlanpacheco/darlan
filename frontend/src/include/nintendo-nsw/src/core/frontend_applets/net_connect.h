
#pragma once

#include <functional>

#include "core/frontend_applets/applet.h"

namespace Core::Frontend {

class NetConnectApplet : public Applet {
public:
    virtual ~NetConnectApplet();
};

class DefaultNetConnectApplet final : public NetConnectApplet {
public:
    void Close() const override;
};

}
