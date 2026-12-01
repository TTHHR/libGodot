
#pragma once

#if !defined(__APPLE__)
#include <malloc.h>
#endif
#include <alloca.h>

#if defined(__APPLE__)
// macOS 的 pthread_setname_np 只有单参数版本(只能重命名当前线程)。
#define PTHREAD_RENAME_SELF
#endif


