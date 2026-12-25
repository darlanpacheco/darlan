
#pragma once

namespace Core::Frontend {

class Applet {
public:
    virtual ~Applet() = default;
    virtual void Close() const = 0;
};

}
