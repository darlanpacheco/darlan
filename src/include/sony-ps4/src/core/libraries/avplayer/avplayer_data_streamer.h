
#pragma once

#include <string_view>

struct AVIOContext;

namespace Libraries::AvPlayer {

class IDataStreamer {
public:
    virtual ~IDataStreamer() = default;
    virtual bool Init(std::string_view path) = 0;
    virtual void Reset() = 0;
    virtual AVIOContext* GetContext() = 0;
};

}
