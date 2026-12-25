

#pragma once

#include <string_view>
#include <vector>
#include "core/memory/dmnt_cheat_types.h"

namespace Core::Memory {

struct CheatList {
    std::vector<CheatEntry> cheats;
    std::vector<RuntimeCheatInfo> menu;

    void Append(CheatList other);
};

class CheatParser {
public:
    virtual ~CheatParser();

    [[nodiscard]] virtual CheatList Parse(std::string_view data) const = 0;
};

class TextCheatParser final : public CheatParser {
public:
    explicit TextCheatParser(bool enable_by_default);
    ~TextCheatParser() override;

    [[nodiscard]] CheatList Parse(std::string_view data) const override;

private:
    bool enable_by_default;
};

}
