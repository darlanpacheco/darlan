#include <cstring>
#include <memory>

#include "core/libraries/audio/audioin.h"
#include "core/libraries/audio/audioin_backend.h"

namespace Libraries::AudioIn {

class NullPortInBackend : public PortInBackend {
public:
    explicit NullPortInBackend(const PortIn& port) : port(port) {}

    int Read(void* out_buffer) override {
        std::memset(out_buffer, 0, port.samples_num * port.sample_size * port.channels_num);
        return port.samples_num;
    }

    void Clear() override {}

    bool IsAvailable() override {
        return false;
    }

private:
    const PortIn& port;
};

std::unique_ptr<PortInBackend> NullAudioIn::Open(PortIn& port) {
    return std::make_unique<NullPortInBackend>(port);
}

}
