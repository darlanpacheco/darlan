add_library(rcheevos
	src/rapi/rc_api_common.c
	src/rapi/rc_api_editor.c
	src/rapi/rc_api_info.c
	src/rapi/rc_api_runtime.c
	src/rapi/rc_api_user.c
	src/rcheevos/alloc.c
	src/rcheevos/condition.c
	src/rcheevos/condset.c
	src/rcheevos/consoleinfo.c
	src/rcheevos/format.c
	src/rcheevos/lboard.c
	src/rcheevos/memref.c
	src/rcheevos/operand.c
	src/rcheevos/rc_validate.c
	src/rcheevos/richpresence.c
	src/rcheevos/runtime.c
	src/rcheevos/runtime_progress.c
	src/rcheevos/trigger.c
	src/rcheevos/value.c
	src/rc_client.c
	src/rc_compat.c
	src/rc_util.c
	src/rhash/md5.c
)

target_include_directories(rcheevos PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_include_directories(rcheevos INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_compile_definitions(rcheevos PRIVATE "RC_NO_THREADS=1" "RC_HASH_NO_DISC" "RC_HASH_NO_ENCRYPTED" "RC_HASH_NO_ROM" "RC_HASH_NO_ZIP")

