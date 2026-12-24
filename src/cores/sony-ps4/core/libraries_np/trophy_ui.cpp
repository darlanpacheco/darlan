#define MINIMP3_IMPLEMENTATION
#include <minimp3_ex.h>

#include "core/libraries_np/trophy_ui.h"

namespace Libraries::Np::NpTrophy {

bool IsTrophyShowing() {
    return false;
}

void ShowNextQueuedTrophy() {}

void AddTrophyToQueue(const std::filesystem::path&, const std::string&, const std::string_view&) {}

}
