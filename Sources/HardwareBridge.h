#ifndef PULSE_HARDWARE_BRIDGE_H
#define PULSE_HARDWARE_BRIDGE_H
#include <stdint.h>
typedef struct { uint32_t user, system, idle, nice; } PBHWCore;
typedef struct {
 char name[32], address[128]; uint64_t received, sent; int active;
} PBHWInterface;
typedef struct {
 char path[1024], source[1024]; uint64_t total, available; int removable;
} PBHWVolume;
// Counts, or a negative native error. Caller owns all supplied buffers.
int pb_hw_cores(PBHWCore *buffer, int capacity);
int pb_hw_interfaces(PBHWInterface *buffer, int capacity);
int pb_hw_volumes(PBHWVolume *buffer, int capacity);
int pb_hw_pressure(int *level); // Kernel category; not a percentage.
uint32_t pb_hw_smc_open(uint32_t *error);
void pb_hw_smc_close(uint32_t connection);
uint32_t pb_hw_smc_read(uint32_t connection, const char *key, double *value);
uint32_t pb_hw_smc_key(uint32_t connection, uint32_t index, char *key);
#endif
