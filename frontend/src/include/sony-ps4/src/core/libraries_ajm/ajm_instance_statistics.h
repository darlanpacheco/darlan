
#pragma once

#include "core/libraries_ajm/ajm_batch.h"

namespace Libraries::Ajm {

class AjmInstanceStatistics {
public:
    void ExecuteJob(AjmJob& job);
    void Reset();

    static AjmInstanceStatistics& Getinstance();
};

}
