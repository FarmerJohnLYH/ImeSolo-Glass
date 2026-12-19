#pragma once
#include <windows.h>

// Only for EdgeEsr 1.17.12 SSE (Win32). These are opaque interfaces owned by the DLL.
// Slot 0 is reserved, never delete a foreign C++ object through this declaration.
namespace esr {
struct Resource {
    int id;
    char type[16];
};
struct Row {
    const char *key, *format, *value;
    int segment, extra;
};
struct Result {
    int status;
    const Row* rows;
    int count;
};
static_assert(sizeof(void*) == 4 && sizeof(Resource) == 20 && sizeof(Row) == 20 && sizeof(Result) == 12,
              "Build the Win32 (x86) target.");

struct Session {
    virtual void reserved() = 0;
    virtual int set(const char*, const char*) = 0;
    virtual int get(const char*, char*, int) = 0;
    virtual int start(const Resource*, int) = 0;
    virtual int stop() = 0;
    virtual int write(const void*, int bytes, int mode) = 0;
    virtual int read(const Result**, const char*) = 0;
};
struct Manager {
    virtual void reserved() = 0;
    virtual int create(Session**) = 0;
    virtual int destroy(Session*) = 0;
    virtual int add(const Resource*, const char*, const char*, int, int, const Resource*, int, int) = 0;
    virtual int remove(const Resource*) = 0;
};
using Init = int(WINAPI*)(Manager**, const char*, int, const char*);
using Uninit = int(WINAPI*)(Manager*);
} // namespace esr
