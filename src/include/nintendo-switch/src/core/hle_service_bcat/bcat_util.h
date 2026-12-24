

#pragma once

#include <algorithm>
#include <array>
#include <cctype>
#include <iterator>

#include "core/hle_service_bcat/bcat_result.h"
#include "core/hle_service_bcat/bcat_types.h"

namespace Service::BCAT {

constexpr Result VerifyNameValidInternal(std::array<char, 0x20> name, char match_char) {
    const auto first_null = std::find(name.begin(), name.end(), '\0');
    const bool has_terminator = first_null != name.end();
    const auto length = static_cast<size_t>(std::distance(name.begin(), first_null));
    const auto bad_chars = std::count_if(name.begin(), first_null, [match_char](char c) {
        return !std::isalnum(static_cast<u8>(c)) && c != '_' && c != match_char;
    });
    if (!has_terminator || length == 0 || bad_chars != 0) {
        LOG_ERROR(Service_BCAT, "Name passed was invalid!");
        return ResultInvalidArgument;
    }

    return ResultSuccess;
}

constexpr Result VerifyNameValidDir(DirectoryName name) {
    return VerifyNameValidInternal(name, '-');
}

constexpr Result VerifyNameValidFile(FileName name) {
    return VerifyNameValidInternal(name, '.');
}

}
