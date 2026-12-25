
#include "sirit/include_sirit/sirit.h"

#include "stream.h"

namespace Sirit {

Id Module::OpControlBarrier(Id execution, Id memory, Id semantics) {
    code->Reserve(4);
    return *code << spv::Op::OpControlBarrier << execution << memory << semantics << EndOp{};
}

Id Module::OpMemoryBarrier(Id scope, Id semantics) {
    code->Reserve(3);
    return *code << spv::Op::OpMemoryBarrier << scope << semantics << EndOp{};
}

}
