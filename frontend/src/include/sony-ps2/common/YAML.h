
#pragma once

#include "Error.h"

#include "ryml.hpp"
#include "ryml_std.hpp"

#include <optional>

std::optional<ryml::Tree> ParseYAMLFromString(ryml::csubstr yaml, ryml::csubstr file_name, Error* error, bool resolve_anchors = false);
