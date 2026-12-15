#ifndef CVITALS_H
#define CVITALS_H

#include <stdint.h>
#include <sys/types.h>
#include <CoreFoundation/CoreFoundation.h>

/// Temperatures from the HID sensor hub (how Apple Silicon exposes them).
/// A CFArray of CFDictionary {"name": CFString, "value": CFNumber (double, °C)}.
/// The caller releases it. NULL when the hub cannot be read.
/// Call from one thread only.
CFArrayRef vitals_copy_temperatures(void);

/// Reads one SMC key (four characters). Returns 0 on success.
/// `type` is the SMC data type as a four-character code ('flt ', 'fpe2', 'ui8 ', ...).
/// `bytes` must hold 32 bytes; `size` receives how many were read.
int vitals_smc_read(const char *key, uint32_t *type, uint8_t *bytes, uint32_t *size);

/// A key's type and size (one call), then its bytes when both are known (one call).
int vitals_smc_key_info(const char *key, uint32_t *type, uint32_t *size);
int vitals_smc_read_bytes(const char *key, uint32_t size, uint8_t *bytes);

/// The SMC's key count and the key at an index, for listing what this Mac has.
int vitals_smc_key_count(uint32_t *count);
int vitals_smc_key_at(uint32_t index, char out[5]);

typedef struct {
    uint64_t cpu_ns;        // user + system CPU time, nanoseconds
    uint64_t footprint;     // physical footprint, bytes (what Activity Monitor calls Memory)
    uint64_t energy_nj;     // energy used, nanojoules
    uint64_t disk_read;     // bytes read from disk
    uint64_t disk_written;  // bytes written to disk
} vitals_proc_usage_t;

/// Usage of one process. Returns 0 on success, -1 when it cannot be read
/// (gone, or not readable by this user).
int vitals_proc_usage(pid_t pid, vitals_proc_usage_t *out);

/// The pid macOS holds responsible for this one (its owning app), or -1.
pid_t vitals_responsible_pid(pid_t pid);

/// CPU ticks for each logical CPU: four values each (user, system, idle, nice).
/// Returns the number of CPUs written, or -1.
int vitals_cpu_ticks(uint32_t *out, int max_cpus);

// Size of a file tree, without following links or leaving the volume.
typedef struct {
    uint64_t allocated;   // blocks used by every file
    uint64_t freed;       // blocks no other file shares: the least a delete gives back
    uint64_t files;
    int64_t newest_mtime; // seconds since 1970, newest file or folder inside
} cv_tree_size_t;
int cv_tree_size(const char *path, cv_tree_size_t *out);

#endif
