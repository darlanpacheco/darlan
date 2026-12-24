
#include <chrono>
#include <cstring>
#include <thread>
#include "audioin.h"
#include "audioin_backend.h"

namespace Libraries::AudioIn {

class SilentInPortBackend : public PortInBackend {
public:
    explicit SilentInPortBackend(const PortIn& port) : port(port) {}

    int Read(void* out_buffer) override {
        const size_t bytes = static_cast<size_t>(port.samples_num) * port.sample_size *
                             port.channels_num;
        std::memset(out_buffer, 0, bytes);
        std::this_thread::sleep_for(std::chrono::microseconds(
            static_cast<u64>(port.samples_num) * 1000000 / (port.freq ? port.freq : 48000)));
        return port.samples_num;
    }

    void Clear() override {}

    bool IsAvailable() override {
        return false;
    }

private:
    const PortIn& port;
};

std::unique_ptr<PortInBackend> FrontendAudioIn::Open(PortIn& port) {
    return std::make_unique<SilentInPortBackend>(port);
}

}
