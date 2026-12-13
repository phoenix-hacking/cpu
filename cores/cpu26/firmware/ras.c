#include "ras.h"

enum ras_action ras_decode(ras_word raw,unsigned domain,unsigned bank,struct ras_record *out)
{
    *out=(struct ras_record){0};
    if (!(raw & 1)) return RAS_NONE;
    /* Never deliver a mismatched identity or address to a guest. */
    if (((raw>>60)&3)!=domain || (domain && bank)) return RAS_STOP;
    out->domain=domain;
    out->device=(raw>>36)&255;
    out->ticket=(raw>>44)&65535;
    out->location=(raw>>16)&0xfffff;
    out->reason=(raw>>5)&7;
    out->count=(raw>>8)&255;
    out->multiple=!!(raw&2);
    out->overflow=!!(raw&4);
    out->uncorrected=!!(raw&8);
    if (out->overflow || !out->count || out->reason==0) return RAS_STOP;
    if (out->uncorrected || out->reason!=1)
        return bank || out->multiple ? RAS_STOP : RAS_ISOLATE;
    return RAS_LOG;
}

/* Service an interrupt from one assigned aperture. The sink logs before
 * acknowledgment and implements the OS's isolation or stop action. */
enum ras_action cpu26_edac(const struct ras_io *io,const struct ras_os *os,unsigned domain)
{
    enum ras_action highest=RAS_NONE;
    if (domain>3) return RAS_STOP;
    for (unsigned i=0;i<(domain ? 1u : 5u);i++) {
        struct ras_record r;
        ras_word word=io->read(io->ctx,i);
        enum ras_action a=ras_decode(word,domain,i,&r);
        if (a==RAS_NONE) continue;
        os->notify(os->ctx,i,a,&r);
        if (a>highest) highest=a;
        /* Stops retain evidence. Only acknowledged reports get W1C. */
        if (a!=RAS_STOP) io->write(io->ctx,i,1);
    }
    if (!domain) {
        ras_word stopped=io->read(io->ctx,5);
        if (stopped) {
            struct ras_record r={.reason=4,.uncorrected=1};
            os->notify(os->ctx,5,RAS_STOP,&r);
            highest=RAS_STOP;
        }
    }
    return highest;
}

static ras_word read_reg(void *base,unsigned bank)
{
    return ((volatile ras_word *)base)[bank];
}
static void ack(void *base,unsigned bank,ras_word x)
{
#ifdef __riscv
    __asm__ volatile ("fence iorw,iorw" ::: "memory");
#endif
    ((volatile ras_word *)base)[bank]=x;
}
enum ras_action cpu26_firmware_poll(volatile ras_word *base,const struct ras_os *os)
{
    const struct ras_io io={(void *)base,read_reg,ack};
    return cpu26_edac(&io,os,0);
}
