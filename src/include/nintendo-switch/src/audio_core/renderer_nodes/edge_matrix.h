
#pragma once

#include <span>

#include "audio_core/renderer_nodes/bit_array.h"
#include "common/alignment.h"
#include "common/common_types.h"

namespace AudioCore::Renderer {
class EdgeMatrix {
public:
    static u64 GetWorkBufferSize(u32 count) {
        return Common::AlignUp(count * count, 0x40) / sizeof(u64);
    }

    void Initialize(std::span<u8> buffer, u64 node_buffer_size, u32 count);

    bool Connected(u32 id, u32 destination_id) const;

    void Connect(u32 id, u32 destination_id);

    void Disconnect(u32 id, u32 destination_id);

    void RemoveEdges(u32 id);

    u32 GetNodeCount() const;

private:
    BitArray edges;
    u32 count;
};

}
