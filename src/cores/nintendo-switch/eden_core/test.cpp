#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <thread>

extern "C" {
bool eden_load(const char* game_path);
void eden_set_input(uint32_t mask);
bool eden_run_frame();
const uint32_t* eden_get_pixels(uint32_t* width, uint32_t* height);
void eden_unload();
}

int main(int argc, char** argv) {
    if (argc < 2) {
        return 2;
    }
    if (!eden_load(argv[1])) {
        std::fprintf(stderr, "load failed\n");
        return 1;
    }
    const int frames = argc > 2 ? std::atoi(argv[2]) : 600;
    const char* dump = argc > 3 ? argv[3] : nullptr;
    int got = 0;
    for (int i = 0; i < frames; i++) {
        if (eden_run_frame()) {
            got++;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(16));
    }
    std::fprintf(stderr, "frames=%d/%d\n", got, frames);
    uint32_t w = 0, h = 0;
    const uint32_t* pixels = eden_get_pixels(&w, &h);
    if (dump != nullptr && pixels != nullptr) {
        std::FILE* f = std::fopen(dump, "wb");
        std::fprintf(f, "P6\n%u %u\n255\n", w, h);
        for (uint32_t i = 0; i < w * h; i++) {
            const uint32_t p = pixels[i];
            const uint8_t rgb[3] = {uint8_t(p >> 16), uint8_t(p >> 8), uint8_t(p)};
            std::fwrite(rgb, 1, 3, f);
        }
        std::fclose(f);
    }
    eden_unload();
    return 0;
}
