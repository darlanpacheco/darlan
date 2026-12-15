
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Np::NpCommerce {

using CommonDialog::BaseParam;
using CommonDialog::Error;
using CommonDialog::Status;

static constexpr u64 MAX_LABEL_LEN = 128;
static constexpr u32 ORBIS_NP_COMMERCE_DIALOG_NUM_TARGETS_MAX = 10;

struct OrbisNpCommerceDialogParam {
    BaseParam baseParam;
    s32 size;
    Libraries::UserService::OrbisUserServiceUserId userId;
    s32 mode;
    u32 serviceLabel;
    const char* const* targets;
    u32 numTargets;
    s32 : 32;
    u64 features;
    void* userData;
    u8 reserved[32];
};
static_assert(sizeof(OrbisNpCommerceDialogParam) == 0x80);

struct OrbisNpCommerceDialogResult {
    s32 result;
    bool authorized;
    char : 8;
    short : 16;
    void* userData;
    u8 reserved[32];
};
static_assert(sizeof(OrbisNpCommerceDialogResult) == 0x30);

static constexpr s32 ORBIS_COMMON_DIALOG_RESULT_OK = 0;
static constexpr s32 ORBIS_COMMON_DIALOG_RESULT_USER_CANCELED = 1;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_RESULT_PURCHASED = 2;

static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_CATEGORY = 0;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_PRODUCT = 1;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_PRODUCT_CODE = 2;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_CHECKOUT = 3;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_DOWNLOADLIST = 4;
static constexpr s32 ORBIS_NP_COMMERCE_DIALOG_MODE_PLUS = 5;

void RegisterLib(HleModuleDefinition& module);

}