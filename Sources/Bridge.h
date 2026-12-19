#ifndef PULSE_BRIDGE_H
#define PULSE_BRIDGE_H
#include <stdint.h>
#include "HardwareBridge.h"
typedef struct {
 int32_t pid; uint32_t uid, flags; uint64_t start_sec, start_usec;
 int identity_ok, usage_ok, usage_error;
 char name[256], path[4096];
 uint64_t cpu_ns, memory, read_bytes, write_bytes;
} PBProcess;
typedef struct {
 uint64_t cpu_user, cpu_system, cpu_idle, cpu_nice;
 uint64_t memory_total, memory_used, memory_compressed, memory_swap;
 uint64_t net_in, net_out; int net_ok;
 uint64_t storage_total, storage_free;
 double battery; int battery_charging, battery_on_battery;
} PBSystem;
int pb_pids(int32_t *buffer, int capacity);
int pb_process_identity(int32_t pid, PBProcess *out);
int pb_process(int32_t pid, PBProcess *out);
int pb_system(PBSystem *out);
int pb_signal(const PBProcess *expected, int force);
int pb_openpty(int *master, int *slave);
#endif
