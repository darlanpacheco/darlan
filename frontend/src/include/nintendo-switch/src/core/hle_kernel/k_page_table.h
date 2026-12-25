
#pragma once

#include "core/hle_kernel/k_page_table_base.h"

namespace Kernel {

class KPageTable final : public KPageTableBase {
public:
    explicit KPageTable(KernelCore& kernel) : KPageTableBase(kernel) {}
    ~KPageTable() = default;
};

}
