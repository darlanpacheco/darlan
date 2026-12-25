
#include "common/assert.h"
#include "common/elf_info.h"
#include "common/logging/log.h"
#include "core/emulator_settings.h"
#include "core/libraries_kernel/orbis_error.h"
#include "core/libraries/libs.h"
#include "core/libraries_sysmodule/libkernel_imports.h"
#include "core/libraries_sysmodule/sysmodule_error.h"
#include "core/libraries_sysmodule/sysmodule_internal.h"
#include "core/libraries_sysmodule/sysmodule_table.h"

namespace Libraries::SysModule {

bool g_need_scelibc = false, g_need_fios2 = false;
static bool g_discmap_preloaded = false;
static std::array<bool, g_num_modules> g_stubbed_modules{};

s32 GetModule(s32 id, s32* handle) {
    if (id == 0) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }
    for (OrbisSysmoduleModuleInternal mod : g_modules_array) {
        if (mod.id != id) {
            continue;
        }
        if (mod.is_loaded < 1) {
            return ORBIS_SYSMODULE_ERROR_UNLOADED;
        }
        if (handle != nullptr) {
            *handle = mod.handle;
        }
        return ORBIS_OK;
    }
    return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
}

bool ShouldHideName(const char* module_name) {
    for (u64 i = 0; i < g_num_modules; i++) {
        OrbisSysmoduleModuleInternal mod = g_modules_array[i];
        if ((mod.flags & OrbisSysmoduleModuleInternalFlags::IsGame) == 0) {
            continue;
        }
        u64 name_length = std::strlen(mod.name);
        char name_copy[0x100];
        std::strncpy(name_copy, mod.name, sizeof(name_copy));
        std::strncpy(&name_copy[name_length], ".prx", 4);
        s32 result = std::strncmp(module_name, name_copy, sizeof(name_copy));
        if (result == 0) {
            return true;
        }

        if (i == 3) {
            result = std::strncmp(module_name, "libSceFios2.sprx", sizeof(name_copy));
        } else if (i == 4) {
            result = std::strncmp(module_name, "libc.sprx", sizeof(name_copy));
        }

        if (result == 0) {
            return true;
        }
    }
    return false;
}

bool IsDebugModule(s32 id) {
    for (OrbisSysmoduleModuleInternal mod : g_modules_array) {
        if (mod.id == id && (mod.flags & OrbisSysmoduleModuleInternalFlags::IsDebug) != 0) {
            return true;
        }
    }
    return false;
}

u32 ValidateModuleId(s32 id) {
    if ((id & 0x7fffffff) == 0) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    s32 sdk_ver = 0;
    ASSERT_MSG(!g_libkernel->sceKernelGetCompiledSdkVersion(&sdk_ver),
               "Failed to retrieve compiled SDK version");

    if (id == 0xb8 && sdk_ver >= Common::ElfInfo::FW_750) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    if (id == 0xb0 && sdk_ver >= Common::ElfInfo::FW_700) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    if (id == 0x80 && sdk_ver >= Common::ElfInfo::FW_300) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    if (IsDebugModule(id) && !EmulatorSettings.IsDevKit()) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    return ORBIS_OK;
}

s32 LoadModuleInternal(s32 index, s32 argc, const void* argv, s32* res_out) {
    OrbisSysmoduleModuleInternal& mod = g_modules_array[index];
    if (mod.is_loaded > 0) {
        mod.is_loaded++;
        return ORBIS_OK;
    }

    s32 start_result = 0;
    if ((mod.flags & OrbisSysmoduleModuleInternalFlags::IsGame) != 0) {
        std::string guest_path = std::string("/app0/sce_module/").append(mod.name);
        guest_path.append(".prx");
        s32 result = g_libkernel->sceKernelLoadStartModuleForSysmodule(
            guest_path.c_str(), argc, argv, 0, nullptr, &start_result);
        if (result < 0) {
            LOG_ERROR(Lib_SysModule, "Failed to load game library {}", guest_path);
            return result;
        } else {
            mod.handle = result;
            mod.is_loaded++;
        }
    } else {
        std::string mod_name = std::string(mod.name);

        if (index == 0xd && EmulatorSettings.IsDevKit()) {
            mod_name.append("_padebug");
        }

        if (index == 0x27 && false ) {
            mod_name.clear();
            mod_name.append(g_modules_array[0x15].name);
        }

        if (index == 0xb3 && EmulatorSettings.IsDevKit()) {
            mod_name.append("_debug");
        }

        if ((mod.flags & OrbisSysmoduleModuleInternalFlags::IsNeo) == 0 &&
            (mod.flags & OrbisSysmoduleModuleInternalFlags::IsNeoMode) != 0 &&
            g_libkernel->sceKernelIsNeoMode() == 1) {
            mod_name.append("ForNeoMode");
        } else if ((mod.flags & OrbisSysmoduleModuleInternalFlags::IsNeo) != 0 &&
                   EmulatorSettings.IsNeo()) {
            mod_name.append("ForNeo");
        }

        mod_name.append(".sprx");

        static s32 stub_handle = 100;
        const std::string guest_path = "/system/common/lib/" + mod_name;
        const s32 handle = g_libkernel->sceKernelLoadStartModuleForSysmodule(
            guest_path.c_str(), argc, argv, 0, nullptr, &start_result);
        if (handle >= 0) {
            mod.handle = handle;
            g_stubbed_modules[index] = false;
        } else if (handle == ORBIS_KERNEL_ERROR_ENOENT) {
            if (Libraries::IsSystemModuleLleAllowed(mod_name)) {
                LOG_INFO(Loader, "No HLE available for {} module", mod_name);
            }
            mod.handle = stub_handle++;
            g_stubbed_modules[index] = true;
            start_result = ORBIS_OK;
        } else {
            LOG_ERROR(Lib_SysModule, "Failed to load system library {}: {:#x}", mod_name, handle);
            return handle;
        }

        mod.is_loaded++;
    }

    if (res_out != nullptr) {
        *res_out = start_result;
    }

    return ORBIS_OK;
}

s32 LoadModule(s32 id, s32 argc, const void* argv, s32* res_out) {
    OrbisSysmoduleModuleInternal requested_module{};
    for (OrbisSysmoduleModuleInternal mod : g_modules_array) {
        if (mod.id == id) {
            requested_module = mod;
            break;
        }
    }
    if (requested_module.id != id || requested_module.id == 0) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    if (requested_module.to_load == nullptr) {
        return ORBIS_SYSMODULE_ERROR_FATAL;
    }

    LOG_INFO(Lib_SysModule, "Loading {}", requested_module.name);

    for (s64 i = requested_module.num_to_load - 1; i >= 0; i--) {
        u32 mod_index = requested_module.to_load[i];
        if ((!EmulatorSettings.IsDevKit() &&
             g_modules_array[mod_index].flags & OrbisSysmoduleModuleInternalFlags::IsDebug) != 0) {
            continue;
        }

        s32 result = 0;
        if (i != 0) {
            result = LoadModuleInternal(mod_index, 0, nullptr, nullptr);
        } else {
            result = LoadModuleInternal(mod_index, argc, argv, res_out);
        }

        if (result != ORBIS_OK) {
            return result;
        }
    }
    return ORBIS_OK;
}

s32 UnloadModule(s32 id, s32 argc, const void* argv, s32* res_out, bool is_internal) {
    OrbisSysmoduleModuleInternal mod{};
    for (s32 i = 0; i < g_modules_array.size(); i++) {
        mod = g_modules_array[i];
        if (mod.id != id) {
            continue;
        }

        if (i != 0x22 || g_discmap_preloaded) {
            for (s32 index : g_preload_list_2) {
                if (index == i && mod.is_loaded == 1) {
                    return ORBIS_OK;
                }
            }
        }

        break;
    }

    if (mod.id != id || mod.id == 0) {
        return ORBIS_SYSMODULE_ERROR_INVALID_VALUE;
    }

    if (mod.num_to_load == 0 || mod.to_load == nullptr) {
        return ORBIS_SYSMODULE_ERROR_FATAL;
    }

    for (s64 i = 0; i < mod.num_to_load; i++) {
        const u16 dep_index = mod.to_load[i];
        OrbisSysmoduleModuleInternal& dep_mod = g_modules_array[dep_index];
        if ((dep_mod.flags & OrbisSysmoduleModuleInternalFlags::IsDebug) != 0 &&
            !EmulatorSettings.IsDevKit()) {
            continue;
        }

        if (dep_mod.is_loaded == 0) {
            return ORBIS_SYSMODULE_ERROR_UNLOADED;
        }

        dep_mod.is_loaded--;

        if (dep_mod.is_loaded == 0 && !g_stubbed_modules[dep_index]) {
            s32 ret = 0;
            s32 unload_ret = 0;
            if (i == 0) {
                ret = g_libkernel->sceKernelStopUnloadModule(dep_mod.handle, argc, argv, 0, nullptr,
                                                             &unload_ret);
                if (res_out) {
                    *res_out = unload_ret;
                }
            } else {
                ret = g_libkernel->sceKernelStopUnloadModule(dep_mod.handle, 0, nullptr, 0, nullptr,
                                                             &unload_ret);
            }

            if (ret < 0) {
                LOG_ERROR(Lib_SysModule, "module unloading failed, ret {:#x}",
                          static_cast<u32>(ret));
                return ret;
            }
        }
    }
    return ORBIS_OK;
}

s32 PreloadModulesForLibkernel() {
    s32 sdk_ver = 0;
    ASSERT_MSG(g_libkernel->sceKernelGetCompiledSdkVersion(&sdk_ver) == 0,
               "Failed to get compiled SDK version");
    for (u32 module_index : g_preload_list_3) {
        if ((module_index == 0x12 || module_index == 0x1e || module_index == 0x24 ||
             module_index == 0x26) &&
            !EmulatorSettings.IsDevKit()) {
            continue;
        }

        if (module_index == 0x22) {
            if (sdk_ver >= Common::ElfInfo::FW_200) {
                continue;
            }
            g_discmap_preloaded = true;
        }

        if (module_index == 0x23 && !EmulatorSettings.IsDevKit()) {
            continue;
        }

        if (module_index == 0x25 && sdk_ver < Common::ElfInfo::FW_450 &&
            !EmulatorSettings.IsDevKit()) {
            continue;
        }

        if (module_index == 0x28 && sdk_ver < Common::ElfInfo::FW_700) {
            continue;
        }

        if ((module_index == 0x29 || module_index == 0x2a) && sdk_ver < Common::ElfInfo::FW_750) {
            continue;
        }

        if (module_index == 1 || module_index == 2) {
            g_modules_array[module_index].is_loaded++;
            continue;
        }

        s32 result = LoadModuleInternal(module_index, 0, nullptr, nullptr);
        if (result != ORBIS_OK) {
            if (g_modules_array[module_index].name == std::string("libc")) {
                ASSERT_MSG(!g_need_scelibc,
                           "libc.prx cannot be loaded, but the guest attempted to use it. "
                           "This usually indicates a corrupted dump.");
            } else if (g_modules_array[module_index].name == std::string("libSceFios2")) {
                ASSERT_MSG(!g_need_fios2,
                           "libSceFios2.prx cannot be loaded, but the guest attempted to use it. "
                           "This usually indicates a corrupted dump.");
            } else {
                LOG_CRITICAL(Lib_SysModule, "Failed to preload {}, expect crashes",
                             g_modules_array[module_index].name);
            }
        }
    }
    return ORBIS_OK;
}

}
