

#include "core/hle_service/services.h"

#include "core/hle_service_acc/acc.h"
#include "core/hle_service_am/am.h"
#include "core/hle_service_aoc/addon_content_manager.h"
#include "core/hle_service_apm/apm.h"
#include "core/hle_service_audio/audio.h"
#include "core/hle_service_bcat/bcat.h"
#include "core/hle_service_bpc/bpc.h"
#include "core/hle_service_btdrv/btdrv.h"
#include "core/hle_service_btm/btm.h"
#include "core/hle_service_caps/caps.h"
#include "core/hle_service_erpt/erpt.h"
#include "core/hle_service_es/es.h"
#include "core/hle_service_eupld/eupld.h"
#include "core/hle_service_fatal/fatal.h"
#include "core/hle_service_fgm/fgm.h"
#include "core/hle_service_filesystem/filesystem.h"
#include "core/hle_service_friend/friend.h"
#include "core/hle_service_glue/glue.h"
#include "core/hle_service_grc/grc.h"
#include "core/hle_service_gpio/gpio.h"
#include "core/hle_service_hid/hid.h"
#include "core/hle_service/ipc_helpers.h"
#include "core/hle_service_i2c/i2c.h"
#include "core/hle_service_jit/jit.h"
#include "core/hle_service_lbl/lbl.h"
#include "core/hle_service_ldn/ldn.h"
#include "core/hle_service_ldr/ldr.h"
#include "core/hle_service_lm/lm.h"
#include "core/hle_service_mig/mig.h"
#include "core/hle_service_mii/mii.h"
#include "core/hle_service_mm/mm_u.h"
#include "core/hle_service_mnpp/mnpp.h"
#include "core/hle_service_ncm/ncm.h"
#include "core/hle_service_nfc/nfc.h"
#include "core/hle_service_nfp/nfp.h"
#include "core/hle_service_ngc/ngc.h"
#include "core/hle_service_nifm/nifm.h"
#include "core/hle_service_nim/nim.h"
#include "core/hle_service_npns/npns.h"
#include "core/hle_service_ns/ns.h"
#include "core/hle_service_nvdrv/nvdrv.h"
#include "core/hle_service_nvnflinger/nvnflinger.h"
#include "core/hle_service_olsc/olsc.h"
#include "core/hle_service_omm/omm.h"
#include "core/hle_service_pcie/pcie.h"
#include "core/hle_service_pctl/pctl.h"
#include "core/hle_service_pcv/pcv.h"
#include "core/hle_service_pm/pm.h"
#include "core/hle_service_prepo/prepo.h"
#include "core/hle_service_psc/psc.h"
#include "core/hle_service_ptm/ptm.h"
#include "core/hle_service_ro/ro.h"
#include "core/hle_service/service.h"
#include "core/hle_service_set/settings.h"
#include "core/hle_service_sm/sm.h"
#include "core/hle_service_sockets/sockets.h"
#include "core/hle_service_spl/spl_module.h"
#include "core/hle_service_ssl/ssl.h"
#include "core/hle_service_wlan/wlan.h"
#include "core/hle_service_tma/tma.h"
#include "core/hle_service_usb/usb.h"
#include "core/hle_service_vi/vi.h"

namespace Service {

Services::Services(std::shared_ptr<SM::ServiceManager>& sm, Core::System& system,
                   std::stop_token token) {
    auto& kernel = system.Kernel();

    system.GetFileSystemController().CreateFactories(*system.GetFilesystem(), false);


    for (auto const& e : std::vector<std::pair<std::string_view, void (*)(Core::System&)>>{
        {"audio",      &Audio::LoopProcess},
        {"FS",         &FileSystem::LoopProcess},
        {"ldn",        &LDN::LoopProcess},
        {"nvservices", &Nvidia::LoopProcess},
        {"bsdsocket",  &Sockets::LoopProcess},
    })
        kernel.RunOnHostCoreProcess(std::string(e.first), [&system, f = e.second] { f(system); }).detach();
    kernel.RunOnHostCoreProcess("vi",         [&, token] { VI::LoopProcess(system, token); }).detach();
    for (auto const& e : std::vector<std::pair<std::string_view, void (*)(Core::System&)>>{
        {"sm",         &SM::LoopProcess},
        {"account",    &Account::LoopProcess},
        {"am",         &AM::LoopProcess},
        {"aoc",        &AOC::LoopProcess},
        {"apm",        &APM::LoopProcess},
        {"bcat",       &BCAT::LoopProcess},
        {"bpc",        &BPC::LoopProcess},
        {"btdrv",      &BtDrv::LoopProcess},
        {"btm",        &BTM::LoopProcess},
        {"capsrv",     &Capture::LoopProcess},
        {"erpt",       &ERPT::LoopProcess},
        {"es",         &ES::LoopProcess},
        {"eupld",      &EUPLD::LoopProcess},
        {"fatal",      &Fatal::LoopProcess},
        {"fgm",        &FGM::LoopProcess},
        {"friends",    &Friend::LoopProcess},
        {"settings",   &Set::LoopProcess},
        {"psc",        &PSC::LoopProcess},
        {"glue",       &Glue::LoopProcess},
        {"grc",        &GRC::LoopProcess},
        {"hid",        &HID::LoopProcess},
        {"jit",        &JIT::LoopProcess},
        {"lbl",        &LBL::LoopProcess},
        {"Loader",     &LDR::LoopProcess},
        {"LogManager.Prod", &LM::LoopProcess},
        {"mig",        &Migration::LoopProcess},
        {"mii",        &Mii::LoopProcess},
        {"mm",         &MM::LoopProcess},
        {"mnpp",       &MNPP::LoopProcess},
        {"NCM",        &NCM::LoopProcess},
        {"nfc",        &NFC::LoopProcess},
        {"nfp",        &NFP::LoopProcess},
        {"ngc",        &NGC::LoopProcess},
        {"nifm",       &NIFM::LoopProcess},
        {"nim",        &NIM::LoopProcess},
        {"nvnflinger", &Nvnflinger::LoopProcess},
        {"npns",       &NPNS::LoopProcess},
        {"ns",         &NS::LoopProcess},
        {"olsc",       &OLSC::LoopProcess},
        {"omm",        &OMM::LoopProcess},
        {"pcie",       &PCIe::LoopProcess},
        {"pctl",       &PCTL::LoopProcess},
        {"pcv",        &PCV::LoopProcess},
        {"prepo",      &PlayReport::LoopProcess},
        {"ProcessManager", &PM::LoopProcess},
        {"ptm",        &PTM::LoopProcess},
        {"ro",         &RO::LoopProcess},
        {"spl",        &SPL::LoopProcess},
        {"ssl",        &SSL::LoopProcess},
        {"wlan",       &WLAN::LoopProcess},
        {"tma",        &TMA::LoopProcess},
        {"usb",        &USB::LoopProcess},
        {"i2c",        &I2C::LoopProcess},
        {"gpio",        &GPIO::LoopProcess},
    })
        kernel.RunOnGuestCoreProcess(std::string(e.first), [&system, f = e.second] { f(system); });
}

}
