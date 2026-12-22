
#pragma once

namespace Dynarmic::FP {

class FPCR;
class FPSR;

template<typename FPT>
FPT FPRecipEstimate(FPT op, FPCR fpcr, FPSR& fpsr);

}
