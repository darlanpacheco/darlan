
#pragma once

#include <atomic>
#include <string>
#include <vector>
#include "common/types.h"
#include "core/libraries/system/commondialog.h"

namespace Libraries::Np::NpCommerce {

enum class CommerceMode : s32 {
    CATEGORY = 0,
    PRODUCT = 1,
    PRODUCT_CODE = 2,
    CHECKOUT = 3,
    DOWNLOADLIST = 4,
    PLUS = 5,
};

enum class CommerceResult : s32 {
    OK = 0,
    USER_CANCELED = 1,
    PURCHASED = 2,
};

struct CommerceDialogState {
    std::vector<std::string> targets;
    std::string username;
    CommerceMode mode{CommerceMode::CATEGORY};
    s32 user_id{-1};
    u32 service_label{0};
    u64 features{0};
    void* user_data{nullptr};
};

class CommerceDialogUi final {
    bool first_render{false};
    CommerceDialogState* state{};
    CommonDialog::Status* status{};
    s32* result{};

public:
    void Answer();
    explicit CommerceDialogUi(CommerceDialogState* state = nullptr,
                              CommonDialog::Status* status = nullptr, s32* result = nullptr);
    ~CommerceDialogUi();
    CommerceDialogUi(const CommerceDialogUi&) = delete;
    CommerceDialogUi& operator=(const CommerceDialogUi&) = delete;
    CommerceDialogUi(CommerceDialogUi&& other) noexcept;
    CommerceDialogUi& operator=(CommerceDialogUi&& other) noexcept;

    void Finish(CommerceResult r);
};

enum class PsStoreIconPos : s32 {
    CENTER = 0,
    LEFT = 1,
    RIGHT = 2,
};

enum class PsStoreIconLayout : s32 {
    DEFAULT = 0,
    FOLLOW_SAFE_AREA = 1,
    FIXED_90 = 2,
};

class PsStoreIconLayer final {
    std::atomic<bool> shown{false};
    std::atomic<PsStoreIconPos> pos{PsStoreIconPos::CENTER};
    std::atomic<PsStoreIconLayout> layout{PsStoreIconLayout::DEFAULT};

public:
    static PsStoreIconLayer& Instance();

    void Show(PsStoreIconPos p);
    void Hide();
    void SetLayout(PsStoreIconLayout l);

};

}
