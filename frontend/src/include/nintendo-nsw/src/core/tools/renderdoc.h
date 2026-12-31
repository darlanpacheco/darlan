

#pragma once

namespace Tools {

class RenderdocAPI {
public:
    explicit RenderdocAPI();
    ~RenderdocAPI();

    void ToggleCapture();

private:
    void* rdoc_api{};
    bool is_capturing{false};
};

}
