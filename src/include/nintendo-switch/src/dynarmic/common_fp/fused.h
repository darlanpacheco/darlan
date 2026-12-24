
#pragma once

namespace Dynarmic::FP {

struct FPUnpacked;

FPUnpacked FusedMulAdd(FPUnpacked addend, FPUnpacked op1, FPUnpacked op2);

}
