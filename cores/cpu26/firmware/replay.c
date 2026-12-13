#include "ras.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
struct test_bus { ras_word bank[6]; unsigned notices,acks; };
static ras_word read_reg(void *p,unsigned i)
{
    assert(i==0);
    return ((struct test_bus *)p)->bank[i];
}
static void clear(void *p,unsigned i,ras_word x)
{
    struct test_bus *t=p;
    assert(t->notices==2 && x==1 && i==0);
    t->bank[i]=0;
    t->acks++;
}
static void notify(void *p,unsigned bank,enum ras_action a,const struct ras_record *r)
{
    struct test_bus *t=p;
    if (bank==5) {assert(a==RAS_STOP && r->reason==4);return;}
    assert(bank==0);
    assert(r->domain==2 && r->device==218 && r->location==0 && r->uncorrected);
    if (!t->notices) {
        assert(a==RAS_STOP && r->overflow && r->reason==1 && r->multiple && r->count==255);
    } else {
        assert(a==RAS_ISOLATE && r->reason==2 && !r->multiple && !r->overflow && r->count==1);
    }
    t->notices++;
}
int main(void)
{
    struct test_bus bus={0};
    const struct ras_io io={&bus,read_reg,clear};
    const struct ras_os os={&bus,notify};
    char line[512];
    while (fgets(line,sizeof line,stdin)) {
        ras_word x;
        if (sscanf(line,"EDAC_SAMPLE %llx",&x)!=1) continue;
        struct ras_record r;
        assert(ras_decode(x,1,0,&r)==RAS_STOP && r.ticket==0 && r.location==0 && r.device==0);
        bus.bank[0]=x;
        (void)cpu26_edac(&io,&os,2);
    }
    assert(bus.notices==2 && bus.acks==1);
    bus.bank[5]=4;
    assert(cpu26_firmware_poll(bus.bank,&os)==RAS_STOP);
    puts("EDAC_PASS records=2 isolate=1 overflow_stop=1 core_stop=1");
}
