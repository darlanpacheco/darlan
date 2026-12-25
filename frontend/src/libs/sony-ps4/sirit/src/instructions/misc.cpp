
#include "sirit/include_sirit/sirit.h"

#include "stream.h"

namespace Sirit {

Id Module::OpUndef(Id result_type) {
    code->Reserve(3);
    return *code << OpId{spv::Op::OpUndef, result_type} << EndOp{};
}

void Module::OpEmitVertex() {
    code->Reserve(1);
    *code << spv::Op::OpEmitVertex << EndOp{};
}

void Module::OpEndPrimitive() {
    code->Reserve(1);
    *code << spv::Op::OpEndPrimitive << EndOp{};
}

void Module::OpEmitStreamVertex(Id stream) {
    code->Reserve(2);
    *code << spv::Op::OpEmitStreamVertex << stream << EndOp{};
}

void Module::OpEndStreamPrimitive(Id stream) {
    code->Reserve(2);
    *code << spv::Op::OpEndStreamPrimitive << stream << EndOp{};
}

Id Module::OpReadClockKHR(Id result_type, Id scope) {
    code->Reserve(4);
    return *code << OpId{spv::Op::OpReadClockKHR, result_type} << scope << EndOp{};
}

}
