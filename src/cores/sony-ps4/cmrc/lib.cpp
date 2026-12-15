        #include <cmrc/cmrc.hpp>
#include <map>
#include <utility>

namespace cmrc {
namespace res {

namespace res_chars {
// These are the files which are available in this resource library
// Pointers to src/resources/big_picture/controller.png
extern const char* const f_3886_src_resources_big_picture_controller_png_begin;
extern const char* const f_3886_src_resources_big_picture_controller_png_end;
// Pointers to src/resources/big_picture/experimental.png
extern const char* const f_e6e9_src_resources_big_picture_experimental_png_begin;
extern const char* const f_e6e9_src_resources_big_picture_experimental_png_end;
// Pointers to src/resources/big_picture/folder.png
extern const char* const f_fa42_src_resources_big_picture_folder_png_begin;
extern const char* const f_fa42_src_resources_big_picture_folder_png_end;
// Pointers to src/resources/big_picture/graphics.png
extern const char* const f_3ce9_src_resources_big_picture_graphics_png_begin;
extern const char* const f_3ce9_src_resources_big_picture_graphics_png_end;
// Pointers to src/resources/big_picture/log.png
extern const char* const f_1f6b_src_resources_big_picture_log_png_begin;
extern const char* const f_1f6b_src_resources_big_picture_log_png_end;
// Pointers to src/resources/big_picture/profiles.png
extern const char* const f_08db_src_resources_big_picture_profiles_png_begin;
extern const char* const f_08db_src_resources_big_picture_profiles_png_end;
// Pointers to src/resources/big_picture/settings.png
extern const char* const f_e578_src_resources_big_picture_settings_png_begin;
extern const char* const f_e578_src_resources_big_picture_settings_png_end;
// Pointers to src/resources/big_picture/trophy.png
extern const char* const f_9c3c_src_resources_big_picture_trophy_png_begin;
extern const char* const f_9c3c_src_resources_big_picture_trophy_png_end;
// Pointers to src/resources/bronze.png
extern const char* const f_c195_src_resources_bronze_png_begin;
extern const char* const f_c195_src_resources_bronze_png_end;
// Pointers to src/resources/gold.png
extern const char* const f_6d93_src_resources_gold_png_begin;
extern const char* const f_6d93_src_resources_gold_png_end;
// Pointers to src/resources/platinum.png
extern const char* const f_a779_src_resources_platinum_png_begin;
extern const char* const f_a779_src_resources_platinum_png_end;
// Pointers to src/resources/shadps4.png
extern const char* const f_4226_src_resources_shadps4_png_begin;
extern const char* const f_4226_src_resources_shadps4_png_end;
// Pointers to src/resources/silver.png
extern const char* const f_0897_src_resources_silver_png_begin;
extern const char* const f_0897_src_resources_silver_png_end;
// Pointers to src/resources/trophy.wav
extern const char* const f_7464_src_resources_trophy_wav_begin;
extern const char* const f_7464_src_resources_trophy_wav_end;
// Pointers to src/resources/amd_rcp_index_table.bin.zstd
extern const char* const f_59a9_src_resources_amd_rcp_index_table_bin_zstd_begin;
extern const char* const f_59a9_src_resources_amd_rcp_index_table_bin_zstd_end;
// Pointers to src/resources/amd_rsqrt_index_table.bin.zstd
extern const char* const f_5b06_src_resources_amd_rsqrt_index_table_bin_zstd_begin;
extern const char* const f_5b06_src_resources_amd_rsqrt_index_table_bin_zstd_end;
}

namespace {

const cmrc::detail::index_type&
get_root_index() {
    static cmrc::detail::directory root_directory_;
    static cmrc::detail::file_or_directory root_directory_fod{root_directory_};
    static cmrc::detail::index_type root_index;
    root_index.emplace("", &root_directory_fod);
    struct dir_inl {
        class cmrc::detail::directory& directory;
    };
    dir_inl root_directory_dir{root_directory_};
    (void)root_directory_dir;
    static auto f_25d9_src_dir = root_directory_dir.directory.add_subdir("src");
    root_index.emplace("src", &f_25d9_src_dir.index_entry);
    static auto f_0294_src_resources_dir = f_25d9_src_dir.directory.add_subdir("resources");
    root_index.emplace("src/resources", &f_0294_src_resources_dir.index_entry);
    static auto f_7c1c_src_resources_big_picture_dir = f_0294_src_resources_dir.directory.add_subdir("big_picture");
    root_index.emplace("src/resources/big_picture", &f_7c1c_src_resources_big_picture_dir.index_entry);
    root_index.emplace(
        "src/resources/big_picture/controller.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "controller.png",
            res_chars::f_3886_src_resources_big_picture_controller_png_begin,
            res_chars::f_3886_src_resources_big_picture_controller_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/experimental.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "experimental.png",
            res_chars::f_e6e9_src_resources_big_picture_experimental_png_begin,
            res_chars::f_e6e9_src_resources_big_picture_experimental_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/folder.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "folder.png",
            res_chars::f_fa42_src_resources_big_picture_folder_png_begin,
            res_chars::f_fa42_src_resources_big_picture_folder_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/graphics.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "graphics.png",
            res_chars::f_3ce9_src_resources_big_picture_graphics_png_begin,
            res_chars::f_3ce9_src_resources_big_picture_graphics_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/log.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "log.png",
            res_chars::f_1f6b_src_resources_big_picture_log_png_begin,
            res_chars::f_1f6b_src_resources_big_picture_log_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/profiles.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "profiles.png",
            res_chars::f_08db_src_resources_big_picture_profiles_png_begin,
            res_chars::f_08db_src_resources_big_picture_profiles_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/settings.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "settings.png",
            res_chars::f_e578_src_resources_big_picture_settings_png_begin,
            res_chars::f_e578_src_resources_big_picture_settings_png_end
        )
    );
    root_index.emplace(
        "src/resources/big_picture/trophy.png",
        f_7c1c_src_resources_big_picture_dir.directory.add_file(
            "trophy.png",
            res_chars::f_9c3c_src_resources_big_picture_trophy_png_begin,
            res_chars::f_9c3c_src_resources_big_picture_trophy_png_end
        )
    );
    root_index.emplace(
        "src/resources/bronze.png",
        f_0294_src_resources_dir.directory.add_file(
            "bronze.png",
            res_chars::f_c195_src_resources_bronze_png_begin,
            res_chars::f_c195_src_resources_bronze_png_end
        )
    );
    root_index.emplace(
        "src/resources/gold.png",
        f_0294_src_resources_dir.directory.add_file(
            "gold.png",
            res_chars::f_6d93_src_resources_gold_png_begin,
            res_chars::f_6d93_src_resources_gold_png_end
        )
    );
    root_index.emplace(
        "src/resources/platinum.png",
        f_0294_src_resources_dir.directory.add_file(
            "platinum.png",
            res_chars::f_a779_src_resources_platinum_png_begin,
            res_chars::f_a779_src_resources_platinum_png_end
        )
    );
    root_index.emplace(
        "src/resources/shadps4.png",
        f_0294_src_resources_dir.directory.add_file(
            "shadps4.png",
            res_chars::f_4226_src_resources_shadps4_png_begin,
            res_chars::f_4226_src_resources_shadps4_png_end
        )
    );
    root_index.emplace(
        "src/resources/silver.png",
        f_0294_src_resources_dir.directory.add_file(
            "silver.png",
            res_chars::f_0897_src_resources_silver_png_begin,
            res_chars::f_0897_src_resources_silver_png_end
        )
    );
    root_index.emplace(
        "src/resources/trophy.wav",
        f_0294_src_resources_dir.directory.add_file(
            "trophy.wav",
            res_chars::f_7464_src_resources_trophy_wav_begin,
            res_chars::f_7464_src_resources_trophy_wav_end
        )
    );
    root_index.emplace(
        "src/resources/amd_rcp_index_table.bin.zstd",
        f_0294_src_resources_dir.directory.add_file(
            "amd_rcp_index_table.bin.zstd",
            res_chars::f_59a9_src_resources_amd_rcp_index_table_bin_zstd_begin,
            res_chars::f_59a9_src_resources_amd_rcp_index_table_bin_zstd_end
        )
    );
    root_index.emplace(
        "src/resources/amd_rsqrt_index_table.bin.zstd",
        f_0294_src_resources_dir.directory.add_file(
            "amd_rsqrt_index_table.bin.zstd",
            res_chars::f_5b06_src_resources_amd_rsqrt_index_table_bin_zstd_begin,
            res_chars::f_5b06_src_resources_amd_rsqrt_index_table_bin_zstd_end
        )
    );
    return root_index;
}

}

cmrc::embedded_filesystem get_filesystem() {
    static auto& index = get_root_index();
    return cmrc::embedded_filesystem{index};
}

} // res
} // cmrc
    