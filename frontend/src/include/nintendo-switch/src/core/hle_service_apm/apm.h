

#pragma once

namespace Core {
class System;
}

namespace Service::APM {

class Module final {
public:
    Module();
    ~Module();
};

void LoopProcess(Core::System& system);

}
