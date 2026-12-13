#include "ras.h"
#define MMIO ((volatile ras_word *)0x10000000UL)
static void report(void *ctx,unsigned bank,enum ras_action action,const struct ras_record *r)
{
    (void)ctx;
    MMIO[8]=((ras_word)r->ticket<<32) | ((ras_word)r->device<<24) |
            ((ras_word)r->location<<16) | ((ras_word)r->reason<<8) | (bank<<4) | action;
}
void poll(void)
{
    const struct ras_os os={0,report};
    enum ras_action action=cpu26_firmware_poll(MMIO,&os);
    MMIO[9]=action;
}
/* The freestanding image supplies the compiler's aggregate zero-fill. */
void *memset(void *dest,int value,__SIZE_TYPE__ size)
{
    unsigned char *bytes=dest;
    for (__SIZE_TYPE__ i=0;i<size;i++) bytes[i]=(unsigned char)value;
    return dest;
}
