#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <thread>

extern "C" {
bool ps2_load_path(const char* path);
bool ps2_run_frame();
const uint32_t* ps2_get_pixels(uint32_t* width, uint32_t* height);
void ps2_unload();
}

int main(int argc, char** argv)
{
	if (argc < 2 || !ps2_load_path(argv[1]))
	{
		std::fprintf(stderr, "load failed\n");
		return 1;
	}
	auto t0 = std::chrono::steady_clock::now();
	const int frames = argc > 2 ? std::atoi(argv[2]) : 600;
	int got = 0;
	for (int i = 0; i < frames; i++)
	{
		if (ps2_run_frame())
			got++;
		if (argc > 3 && i % 150 == 149)
		{
			uint32_t w2 = 0, h2 = 0;
			const uint32_t* p2 = ps2_get_pixels(&w2, &h2);
			if (p2)
			{
				char name[512];
				std::snprintf(name, sizeof(name), "%s_%d.ppm", argv[3], i);
				std::FILE* f2 = std::fopen(name, "wb");
				std::fprintf(f2, "P6\n%u %u\n255\n", w2, h2);
				for (uint32_t k = 0; k < w2 * h2; k++)
				{
					const uint8_t rgb[3] = {uint8_t(p2[k] >> 16), uint8_t(p2[k] >> 8), uint8_t(p2[k])};
					std::fwrite(rgb, 1, 3, f2);
				}
				std::fclose(f2);
			}
		}
		std::this_thread::sleep_for(std::chrono::milliseconds(16));
	}
	std::fprintf(stderr, "frames=%d/%d loop=%.1fs\n", got, frames, std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count());
	uint32_t w = 0, h = 0;
	const uint32_t* px = ps2_get_pixels(&w, &h);
	if (argc > 3 && px)
	{
		std::FILE* f = std::fopen(argv[3], "wb");
		std::fprintf(f, "P6\n%u %u\n255\n", w, h);
		for (uint32_t i = 0; i < w * h; i++)
		{
			const uint8_t rgb[3] = {uint8_t(px[i] >> 16), uint8_t(px[i] >> 8), uint8_t(px[i])};
			std::fwrite(rgb, 1, 3, f);
		}
		std::fclose(f);
	}
	ps2_unload();
	std::fprintf(stderr, "total=%.1fs\n", std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count());
	return 0;
}
