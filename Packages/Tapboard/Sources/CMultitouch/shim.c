#include "CMultitouch.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>

#define MISSING -1000

static void *handle;
static CFMutableArrayRef (*p_MTDeviceCreateList)(void);
static void (*p_MTRegisterContactFrameCallback)(void *, MTContactCallback);
static void (*p_MTUnregisterContactFrameCallback)(void *, MTContactCallback);
static int32_t (*p_MTDeviceStart)(void *, int32_t);
static int32_t (*p_MTDeviceStop)(void *);
static bool (*p_MTDeviceIsBuiltIn)(void *);
static int32_t (*p_MTDeviceGetDeviceID)(void *, uint64_t *);
static int32_t (*p_MTDeviceGetSensorSurfaceDimensions)(void *, int32_t *, int32_t *);
static int32_t (*p_MTDeviceGetFamilyID)(void *, int32_t *);
static CFTypeRef (*p_MTActuatorCreateFromDeviceID)(uint64_t);
static int32_t (*p_MTActuatorOpen)(CFTypeRef);
static int32_t (*p_MTActuatorClose)(CFTypeRef);
static int32_t (*p_MTActuatorActuate)(CFTypeRef, int32_t, uint32_t, float, float);

static CFMutableArrayRef devices;

#define LOAD(name)                                                  \
    p_##name = (__typeof__(p_##name))dlsym(handle, #name);          \
    if (!p_##name) { missing++; fprintf(stderr, "missing symbol: %s\n", #name); }

int mt_load(void) {
    if (handle) return 0;
    handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!handle) {
        fprintf(stderr, "dlopen failed: %s\n", dlerror());
        return -1;
    }
    int missing = 0;
    LOAD(MTDeviceCreateList)
    LOAD(MTRegisterContactFrameCallback)
    LOAD(MTUnregisterContactFrameCallback)
    LOAD(MTDeviceStart)
    LOAD(MTDeviceStop)
    LOAD(MTDeviceIsBuiltIn)
    LOAD(MTDeviceGetDeviceID)
    LOAD(MTDeviceGetSensorSurfaceDimensions)
    LOAD(MTDeviceGetFamilyID)
    LOAD(MTActuatorCreateFromDeviceID)
    LOAD(MTActuatorOpen)
    LOAD(MTActuatorClose)
    LOAD(MTActuatorActuate)
    if (p_MTDeviceCreateList) devices = p_MTDeviceCreateList();
    return missing;
}

int mt_touch_size(void) { return (int)sizeof(MTTouch); }

/* tapboard: a fresh device list after a trackpad was connected or disconnected. The caller stops
   every device of the old list first. */
void mt_reload_devices(void) {
    if (!p_MTDeviceCreateList) return;
    if (devices) CFRelease(devices);
    devices = p_MTDeviceCreateList();
}

int mt_device_count(void) { return devices ? (int)CFArrayGetCount(devices) : 0; }

void *mt_device_at(int index) {
    if (!devices || index < 0 || index >= CFArrayGetCount(devices)) return NULL;
    return (void *)CFArrayGetValueAtIndex(devices, index);
}

bool mt_device_is_builtin(void *d) { return p_MTDeviceIsBuiltIn ? p_MTDeviceIsBuiltIn(d) : false; }
int32_t mt_device_id(void *d, uint64_t *out) { return p_MTDeviceGetDeviceID ? p_MTDeviceGetDeviceID(d, out) : MISSING; }
int32_t mt_device_dimensions(void *d, int32_t *w, int32_t *h) {
    return p_MTDeviceGetSensorSurfaceDimensions ? p_MTDeviceGetSensorSurfaceDimensions(d, w, h) : MISSING;
}
int32_t mt_device_family(void *d, int32_t *f) { return p_MTDeviceGetFamilyID ? p_MTDeviceGetFamilyID(d, f) : MISSING; }

void mt_register(void *d, MTContactCallback cb) { if (p_MTRegisterContactFrameCallback) p_MTRegisterContactFrameCallback(d, cb); }
void mt_unregister(void *d, MTContactCallback cb) { if (p_MTUnregisterContactFrameCallback) p_MTUnregisterContactFrameCallback(d, cb); }
int32_t mt_start(void *d) { return p_MTDeviceStart ? p_MTDeviceStart(d, 0) : MISSING; }
int32_t mt_stop(void *d) { return p_MTDeviceStop ? p_MTDeviceStop(d) : MISSING; }

void *mt_actuator_create(uint64_t id) {
    return p_MTActuatorCreateFromDeviceID ? (void *)p_MTActuatorCreateFromDeviceID(id) : NULL;
}
int32_t mt_actuator_open(void *a) { return p_MTActuatorOpen ? p_MTActuatorOpen((CFTypeRef)a) : MISSING; }
int32_t mt_actuator_close(void *a) { return p_MTActuatorClose ? p_MTActuatorClose((CFTypeRef)a) : MISSING; }
int32_t mt_actuator_actuate(void *a, int32_t id, uint32_t a1, float a2, float a3) {
    return p_MTActuatorActuate ? p_MTActuatorActuate((CFTypeRef)a, id, a1, a2, a3) : MISSING;
}
