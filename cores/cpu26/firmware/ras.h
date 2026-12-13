#ifndef CPU26_RAS_H
#define CPU26_RAS_H
/* One 64-bit native-endian register per eight bytes on the trusted
 * service adapter. The adapter supplies the principal independently. */
typedef unsigned long long ras_word;
struct ras_io {
    void *ctx;
    ras_word (*read)(void *,unsigned);
    void (*write)(void *,unsigned,ras_word);
};
struct ras_record {
    unsigned domain,device,ticket,location,reason,count;
    unsigned multiple,overflow,uncorrected;
};
enum ras_action { RAS_NONE, RAS_LOG, RAS_ISOLATE, RAS_STOP };
struct ras_os {
    void *ctx;
    void (*notify)(void *,unsigned,enum ras_action,const struct ras_record *);
};
enum ras_action ras_decode(ras_word,unsigned,unsigned,struct ras_record *);
enum ras_action cpu26_edac(const struct ras_io *,const struct ras_os *,unsigned);
enum ras_action cpu26_firmware_poll(volatile ras_word *,const struct ras_os *);
#endif
