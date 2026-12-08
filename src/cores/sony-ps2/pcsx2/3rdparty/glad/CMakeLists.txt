add_library(glad
	src/gl.c
)

target_include_directories(glad PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(glad PRIVATE Threads::Threads "${CMAKE_DL_LIBS}")

if(WIN32)
	target_sources(glad PRIVATE
		src/wgl.c
	)
else()
	target_sources(glad PRIVATE
		src/egl.c
	)
endif()
