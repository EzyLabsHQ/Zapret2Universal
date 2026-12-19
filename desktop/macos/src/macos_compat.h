/* Force-included (-include) into every zapret2 source when building for macOS.
   Covers small API differences without touching upstream code. */
#pragma once
#ifdef __APPLE__
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/random.h>
#include <pthread.h>
#define st_mtim st_mtimespec
#define ZAPRET_MACOS 1
#endif
