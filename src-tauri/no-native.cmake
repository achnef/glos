# Used by the Mac build (CMAKE_PROJECT_INCLUDE): whisper.cpp must run on every Apple Silicon Mac,
# not be tuned to the machine that builds it (which also fails to compile on GitHub's Macs).
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
