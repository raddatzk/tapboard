#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <stdint.h>
#include <stdbool.h>

// tapboard: copied from the spike (spike/Sources/CMultitouch). Layout of the private MultitouchSupport structs as reverse-engineered by the
// community (OpenMultitouchSupport, M5MultitouchSupport). 96 bytes per touch.
typedef struct { float x; float y; } MTPoint;
typedef struct { MTPoint position; MTPoint velocity; } MTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;   // stable id of a finger for the duration of a touch
    int32_t state;       // 0 notTracking .. 7 outOfRange, 3 makeTouch, 4 touching, 5 breakTouch
    int32_t fingerID;
    int32_t handID;
    MTVector normalized; // 0..1, origin bottom-left (to be verified)
    float zTotal;        // contact size / pressure proxy
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absolute;   // millimetres
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTTouch;

typedef int (*MTContactCallback)(void *device, const MTTouch *touches, int32_t count, double timestamp, int32_t frame);

/// Loads the framework. Returns 0 if every symbol was found, -1 if dlopen failed,
/// otherwise the number of missing symbols (printed to stderr).
int mt_load(void);
int mt_touch_size(void);

int mt_device_count(void);
void mt_reload_devices(void);
void *mt_device_at(int index);
bool mt_device_is_builtin(void *device);
int32_t mt_device_id(void *device, uint64_t *outID);
int32_t mt_device_dimensions(void *device, int32_t *width, int32_t *height);
int32_t mt_device_family(void *device, int32_t *family);

void mt_register(void *device, MTContactCallback callback);
void mt_unregister(void *device, MTContactCallback callback);
int32_t mt_start(void *device);
int32_t mt_stop(void *device);

void *mt_actuator_create(uint64_t deviceID);
int32_t mt_actuator_open(void *actuator);
int32_t mt_actuator_close(void *actuator);
int32_t mt_actuator_actuate(void *actuator, int32_t actuationID, uint32_t arg1, float arg2, float arg3);

#endif
