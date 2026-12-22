
#pragma once

#include <vector>
#include "common/endian.h"
#include "common/io_file.h"
#include "common/types.h"

static constexpr u32 TRP_MAGIC = 0xDCA24D00;
static constexpr u8 ENTRY_FLAG_PNG = 0;
static constexpr u8 ENTRY_FLAG_ENCRYPTED_XML = 3;

struct TrpHeader {
    u32_be magic;
    u32_be version;
    u64_be file_size;
    u32_be entry_num;
    u32_be entry_size;
    u32_be dev_flag;
    unsigned char digest[20];
    u32_be key_index;
    unsigned char padding[44];
};

struct TrpEntry {
    char entry_name[32];
    u64_be entry_pos;
    u64_be entry_len;
    u32_be flag;
    unsigned char padding[12];
};

class TRP {
public:
    TRP();
    ~TRP();
    bool Extract(const std::filesystem::path& trophyPath, std::string npCommId,
                 const std::filesystem::path& outputPath);

private:
    bool ProcessPngEntry(Common::FS::IOFile& file, const TrpEntry& entry,
                         const std::filesystem::path& outputPath, std::string_view name);
    bool ProcessEncryptedXmlEntry(Common::FS::IOFile& file, const TrpEntry& entry,
                                  const std::filesystem::path& outputPath, std::string_view name,
                                  const std::array<u8, 16>& user_key, const std::string& npCommId);
};
