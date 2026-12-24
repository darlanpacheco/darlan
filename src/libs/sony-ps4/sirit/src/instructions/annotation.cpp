
#include <span>

#include "sirit/include_sirit/sirit.h"

#include "stream.h"

namespace Sirit {

Id Module::Decorate(Id target, spv::Decoration decoration, std::span<const Literal> literals) {
    annotations->Reserve(3 + literals.size());
    return *annotations << spv::Op::OpDecorate << target << decoration << literals << EndOp{};
}

Id Module::MemberDecorate(Id structure_type, Literal member, spv::Decoration decoration,
                          std::span<const Literal> literals) {
    annotations->Reserve(4 + literals.size());
    return *annotations << spv::Op::OpMemberDecorate << structure_type << member << decoration
                        << literals << EndOp{};
}

}
