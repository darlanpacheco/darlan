
#pragma once

#include <functional>

#include "core/frontend/applets/applet.h"

namespace Core::Frontend {

class MiiEditApplet : public Applet {
public:
    using MiiEditCallback = std::function<void()>;

    virtual ~MiiEditApplet();

    virtual void ShowMiiEdit(const MiiEditCallback& callback) const = 0;
};

class DefaultMiiEditApplet final : public MiiEditApplet {
public:
    void Close() const override;
    void ShowMiiEdit(const MiiEditCallback& callback) const override;
};

}
