
#include <algorithm>
#include "common/logging/log.h"
#include "core/libraries/np/np_commerce/np_commerce_ui.h"

using namespace Libraries::CommonDialog;
using namespace Libraries::Np::NpCommerce;

static const char* ModeTitle(CommerceMode m) {
    switch (m) {
    case CommerceMode::CATEGORY:
        return "shadNet Store";
    case CommerceMode::PRODUCT:
        return "Product";
    case CommerceMode::PRODUCT_CODE:
        return "Redeem Code";
    case CommerceMode::CHECKOUT:
        return "Purchase Confirmation";
    case CommerceMode::DOWNLOADLIST:
        return "My Downloads";
    case CommerceMode::PLUS:
        return "shadNet Plus";
    default:
        return "shadNet Store";
    }
}

static const char* ModeActionLabel(CommerceMode m) {
    switch (m) {
    case CommerceMode::CATEGORY:
    case CommerceMode::PRODUCT:
    case CommerceMode::CHECKOUT:
        return "Simulate purchase";
    case CommerceMode::PRODUCT_CODE:
        return "Redeem code";
    case CommerceMode::PLUS:
        return "Join SN Plus";
    case CommerceMode::DOWNLOADLIST:
    default:
        return nullptr;
    }
}

static const char* ModeEmptyText(CommerceMode m) {
    switch (m) {
    case CommerceMode::CATEGORY:
        return "Top store category.";
    case CommerceMode::PRODUCT_CODE:
        return "Enter a promotion code.";
    case CommerceMode::DOWNLOADLIST:
        return "All downloadable content.";
    case CommerceMode::PLUS:
        return "Join shadNet Plus.";
    default:
        return "No product specified.";
    }
}

static const char* ModeDescription(CommerceMode m) {
    switch (m) {
    case CommerceMode::CATEGORY:
        return "Browsing a store category.";
    case CommerceMode::PRODUCT:
        return "Viewing a product.";
    case CommerceMode::PRODUCT_CODE:
        return "Redeeming a promotion code.";
    case CommerceMode::CHECKOUT:
        return "Confirming a purchase.";
    case CommerceMode::DOWNLOADLIST:
        return "Viewing owned downloads.";
    case CommerceMode::PLUS:
        return "Joining shadNet Plus.";
    default:
        return "";
    }
}

static std::string DescribeFeatures(u64 features) {
    if (features == 0) {
        return "none";
    }
    std::string out;
    if (features & 0x1) {
        out += "Realtime Multiplay";
    }
    if (out.empty()) {
        return "unknown";
    }
    return out;
}

struct ParsedTarget {
    std::string service;
    std::string product;
    std::string sku;
};

static ParsedTarget ParseTarget(const std::string& t) {
    ParsedTarget out;
    std::string s = t;
    if (const auto colon = s.find(':'); colon != std::string::npos) {
        out.service = s.substr(0, colon);
        s = s.substr(colon + 1);
    }
    if (const auto dash = s.find('-'); dash != std::string::npos) {
        out.product = s.substr(0, dash);
        out.sku = s.substr(dash + 1);
    } else {
        out.product = s;
    }
    return out;
}

CommerceDialogUi::CommerceDialogUi(CommerceDialogState* state, Status* status, s32* result)
    : state(state), status(status), result(result) {
    Answer();
}

CommerceDialogUi::~CommerceDialogUi() {
    Finish(CommerceResult::USER_CANCELED);
}

CommerceDialogUi::CommerceDialogUi(CommerceDialogUi&& other) noexcept
    : first_render(other.first_render), state(other.state), status(other.status),
      result(other.result) {
    other.state = nullptr;
    other.status = nullptr;
    other.result = nullptr;
}

CommerceDialogUi& CommerceDialogUi::operator=(CommerceDialogUi&& other) noexcept {
    if (this != &other) {
        first_render = other.first_render;
        state = other.state;
        status = other.status;
        result = other.result;
        other.state = nullptr;
        other.status = nullptr;
        other.result = nullptr;
        Answer();
    }
    return *this;
}

void CommerceDialogUi::Finish(CommerceResult r) {
    if (result) {
        *result = static_cast<s32>(r);
    }
    if (status) {
        *status = Status::FINISHED;
    }
    state = nullptr;
    status = nullptr;
    result = nullptr;
    
}

PsStoreIconLayer& PsStoreIconLayer::Instance() {
    static PsStoreIconLayer instance;
    return instance;
}

void PsStoreIconLayer::Show(PsStoreIconPos p) {
    pos.store(p);
    if (!shown.exchange(true)) {
    }
}

void PsStoreIconLayer::Hide() {
    if (shown.exchange(false)) {
    }
}

void PsStoreIconLayer::SetLayout(PsStoreIconLayout l) {
    layout.store(l);
}

void CommerceDialogUi::Answer() {
    if (status && (*status == Status::RUNNING)) {
        Finish(CommerceResult::USER_CANCELED);
    }
}
