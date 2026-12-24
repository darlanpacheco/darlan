

#include "dynarmic/frontend_A32_translate_impl/a32_translate_impl.h"
#include "dynarmic/interface_A32/config.h"

namespace Dynarmic::A32 {

bool TranslatorVisitor::arm_PLD_imm(bool , bool R, Reg , Imm<12> ) {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    const auto exception = R ? Exception::PreloadData : Exception::PreloadDataWithIntentToWrite;
    return RaiseException(exception);
}

bool TranslatorVisitor::arm_PLD_reg(bool , bool R, Reg , Imm<5> , ShiftType , Reg ) {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    const auto exception = R ? Exception::PreloadData : Exception::PreloadDataWithIntentToWrite;
    return RaiseException(exception);
}

bool TranslatorVisitor::arm_SEV() {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    return RaiseException(Exception::SendEvent);
}

bool TranslatorVisitor::arm_SEVL() {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    return RaiseException(Exception::SendEventLocal);
}

bool TranslatorVisitor::arm_WFE() {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    return RaiseException(Exception::WaitForEvent);
}

bool TranslatorVisitor::arm_WFI() {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    return RaiseException(Exception::WaitForInterrupt);
}

bool TranslatorVisitor::arm_YIELD() {
    if (!conf.hook_hint_instructions) {
        return true;
    }

    return RaiseException(Exception::Yield);
}

}
