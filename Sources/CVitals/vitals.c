#include "CVitals.h"

#include <string.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <IOKit/IOKitLib.h>

// MARK: - HID sensor hub (temperatures)
//
// These IOKit functions are exported but not in the public headers. They are
// how the system's own tools read Apple Silicon's temperature sensors without
// root.

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct __IOHIDEvent *IOHIDEventRef;

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef match);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef property);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options, int64_t timestamp);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

#define kHIDPageAppleVendor 0xff00
#define kHIDUsageAppleVendorTemperatureSensor 0x0005
#define kHIDEventTypeTemperature 15
#define kHIDEventFieldTemperatureLevel (kHIDEventTypeTemperature << 16)

static IOHIDEventSystemClientRef hid_client = NULL;

CFArrayRef vitals_copy_temperatures(void) {
    if (hid_client == NULL) {
        hid_client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (hid_client == NULL) return NULL;
        int page = kHIDPageAppleVendor, usage = kHIDUsageAppleVendorTemperatureSensor;
        CFNumberRef pageNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &page);
        CFNumberRef usageNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usage);
        const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
        const void *values[] = {pageNum, usageNum};
        CFDictionaryRef match = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                                   &kCFTypeDictionaryKeyCallBacks,
                                                   &kCFTypeDictionaryValueCallBacks);
        IOHIDEventSystemClientSetMatching(hid_client, match);
        CFRelease(match);
        CFRelease(pageNum);
        CFRelease(usageNum);
    }

    CFArrayRef services = IOHIDEventSystemClientCopyServices(hid_client);
    if (services == NULL) return NULL;

    CFMutableArrayRef out = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    CFIndex n = CFArrayGetCount(services);
    for (CFIndex i = 0; i < n; i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        if (service == NULL) continue;
        CFTypeRef name = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
        if (name == NULL) continue;
        if (CFGetTypeID(name) != CFStringGetTypeID()) { CFRelease(name); continue; }

        IOHIDEventRef event = IOHIDServiceClientCopyEvent(service, kHIDEventTypeTemperature, 0, 0);
        if (event == NULL) { CFRelease(name); continue; }
        double value = IOHIDEventGetFloatValue(event, kHIDEventFieldTemperatureLevel);
        CFRelease(event);

        if (value > -40.0 && value < 150.0) {
            CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &value);
            const void *keys[] = {CFSTR("name"), CFSTR("value")};
            const void *values[] = {name, num};
            CFDictionaryRef d = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                                   &kCFTypeDictionaryKeyCallBacks,
                                                   &kCFTypeDictionaryValueCallBacks);
            CFArrayAppendValue(out, d);
            CFRelease(d);
            CFRelease(num);
        }
        CFRelease(name);
    }
    CFRelease(services);
    return out;
}

// MARK: - SMC (fans, power)
//
// The AppleSMC user client takes one 80-byte struct in and out on selector 2.
// Command 9 asks for a key's type and size, command 5 reads it.

typedef struct {
    char major, minor, build, reserved;
    uint16_t release;
} smc_vers_t;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} smc_plimit_t;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} smc_keyinfo_t;

typedef struct {
    uint32_t key;
    smc_vers_t vers;
    smc_plimit_t pLimitData;
    smc_keyinfo_t keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} smc_param_t;

_Static_assert(sizeof(smc_param_t) == 80, "SMC struct must be 80 bytes");

#define SMC_SELECTOR 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_READ_INDEX 8
#define SMC_CMD_READ_KEYINFO 9

static io_connect_t smc_conn = 0;

static int smc_open(void) {
    if (smc_conn != 0) return 0;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == 0) return -1;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &smc_conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) { smc_conn = 0; return -1; }
    return 0;
}

static int smc_call(smc_param_t *in, smc_param_t *out) {
    size_t outSize = sizeof(smc_param_t);
    kern_return_t kr = IOConnectCallStructMethod(smc_conn, SMC_SELECTOR, in, sizeof(smc_param_t), out, &outSize);
    if (kr != KERN_SUCCESS || out->result != 0) return -1;
    return 0;
}

static uint32_t fourcc(const char *k) {
    return ((uint32_t)(uint8_t)k[0] << 24) | ((uint32_t)(uint8_t)k[1] << 16) |
           ((uint32_t)(uint8_t)k[2] << 8) | (uint32_t)(uint8_t)k[3];
}

int vitals_smc_read(const char *key, uint32_t *type, uint8_t *bytes, uint32_t *size) {
    if (smc_open() != 0) return -1;
    smc_param_t in, out;

    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (smc_call(&in, &out) != 0) return -1;
    uint32_t dataSize = out.keyInfo.dataSize;
    uint32_t dataType = out.keyInfo.dataType;
    if (dataSize > 32) dataSize = 32;

    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.keyInfo.dataSize = dataSize;
    in.data8 = SMC_CMD_READ_BYTES;
    if (smc_call(&in, &out) != 0) return -1;

    *type = dataType;
    *size = dataSize;
    memcpy(bytes, out.bytes, dataSize);
    return 0;
}

int vitals_smc_key_info(const char *key, uint32_t *type, uint32_t *size) {
    if (smc_open() != 0) return -1;
    smc_param_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.data8 = SMC_CMD_READ_KEYINFO;
    if (smc_call(&in, &out) != 0) return -1;
    *type = out.keyInfo.dataType;
    *size = out.keyInfo.dataSize > 32 ? 32 : out.keyInfo.dataSize;
    return 0;
}

int vitals_smc_read_bytes(const char *key, uint32_t size, uint8_t *bytes) {
    if (smc_open() != 0) return -1;
    if (size > 32) size = 32;
    smc_param_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = fourcc(key);
    in.keyInfo.dataSize = size;
    in.data8 = SMC_CMD_READ_BYTES;
    if (smc_call(&in, &out) != 0) return -1;
    memcpy(bytes, out.bytes, size);
    return 0;
}

int vitals_smc_key_count(uint32_t *count) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32] = {0};
    if (vitals_smc_read("#KEY", &type, bytes, &size) != 0 || size < 4) return -1;
    *count = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
    return 0;
}

int vitals_smc_key_at(uint32_t index, char out_key[5]) {
    if (smc_open() != 0) return -1;
    smc_param_t in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.data8 = SMC_CMD_READ_INDEX;
    in.data32 = index;
    if (smc_call(&in, &out) != 0) return -1;
    out_key[0] = (char)(out.key >> 24);
    out_key[1] = (char)(out.key >> 16);
    out_key[2] = (char)(out.key >> 8);
    out_key[3] = (char)out.key;
    out_key[4] = 0;
    return 0;
}

// MARK: - Processes

static double ticks_to_ns = 0;

int vitals_proc_usage(pid_t pid, vitals_proc_usage_t *out) {
    if (ticks_to_ns == 0) {
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        ticks_to_ns = (double)tb.numer / (double)tb.denom;
    }
    struct rusage_info_v6 ri;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&ri) != 0) return -1;
    out->cpu_ns = (uint64_t)((double)(ri.ri_user_time + ri.ri_system_time) * ticks_to_ns);
    out->footprint = ri.ri_phys_footprint;
    out->energy_nj = ri.ri_energy_nj;
    out->disk_read = ri.ri_diskio_bytesread;
    out->disk_written = ri.ri_diskio_byteswritten;
    return 0;
}

// The process macOS holds responsible for another (a WebKit page or an XPC
// helper is "owned" by the app that started it). Exported, not in the headers;
// Activity Monitor groups by the same thing.
extern pid_t responsibility_get_pid_responsible_for_pid(pid_t pid);

pid_t vitals_responsible_pid(pid_t pid) {
    return responsibility_get_pid_responsible_for_pid(pid);
}

// MARK: - CPU

int vitals_cpu_ticks(uint32_t *out, int max_cpus) {
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t infoCount = 0;
    kern_return_t kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount);
    if (kr != KERN_SUCCESS) return -1;
    int n = (int)count < max_cpus ? (int)count : max_cpus;
    for (int i = 0; i < n; i++) {
        out[i * 4 + 0] = (uint32_t)info[i * CPU_STATE_MAX + CPU_STATE_USER];
        out[i * 4 + 1] = (uint32_t)info[i * CPU_STATE_MAX + CPU_STATE_SYSTEM];
        out[i * 4 + 2] = (uint32_t)info[i * CPU_STATE_MAX + CPU_STATE_IDLE];
        out[i * 4 + 3] = (uint32_t)info[i * CPU_STATE_MAX + CPU_STATE_NICE];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, (vm_size_t)infoCount * sizeof(integer_t));
    return n;
}

// MARK: - Tree size

#include <fts.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <unistd.h>

// Bytes only this file holds. APFS clones (pnpm, Xcode) share blocks, so the
// plain size overstates what deleting one copy gives back.
static int64_t private_size(const char *path) {
    struct attrlist al = {0};
    al.bitmapcount = ATTR_BIT_MAP_COUNT;
    al.forkattr = ATTR_CMNEXT_PRIVATESIZE;
    struct __attribute__((packed)) { uint32_t length; int64_t size; } buf = {0};
    if (getattrlist(path, &al, &buf, sizeof buf, FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW) != 0) return -1;
    return buf.length >= sizeof buf ? buf.size : -1;
}

int cv_tree_size(const char *path, cv_tree_size_t *out) {
    *out = (cv_tree_size_t){0};
    char *roots[] = {(char *)path, NULL};
    FTS *fts = fts_open(roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!fts) return -1;
    FTSENT *e;
    while ((e = fts_read(fts))) {
        if (e->fts_info != FTS_F && e->fts_info != FTS_D) continue;
        const struct stat *st = e->fts_statp;
        if (st->st_mtimespec.tv_sec > out->newest_mtime) out->newest_mtime = st->st_mtimespec.tv_sec;
        if (e->fts_info != FTS_F) continue;
        uint64_t blocks = (uint64_t)st->st_blocks * 512;
        out->files++;
        out->allocated += blocks;
        if (blocks == 0 || st->st_nlink > 1) continue; // another hard link may keep it
        int64_t own = private_size(e->fts_accpath);
        out->freed += own < 0 || (uint64_t)own > blocks ? blocks : (uint64_t)own;
    }
    fts_close(fts);
    return 0;
}
