
#pragma once

#include <memory>
#include <string>
#include <string_view>
#include <vector>
#include "common/settings_enums.h"

namespace AudioCore {
class AudioManager;

namespace Sink {

class Sink;

std::vector<Settings::AudioEngine> GetSinkIDs();

std::vector<std::string> GetDeviceListForSink(Settings::AudioEngine sink_id, bool capture);

std::unique_ptr<Sink> CreateSinkFromID(Settings::AudioEngine sink_id, std::string_view device_id);

}
}
