#include "HardwareBridge.h"
#include <mach/mach.h>
#include <IOKit/IOKitLib.h>
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/route.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

int pb_hw_cores(PBHWCore *buffer, int capacity) {
 if(!buffer || capacity<=0) return -EINVAL;
 natural_t n=0; processor_info_array_t data=NULL; mach_msg_type_number_t count=0;
 mach_port_t host=mach_host_self();
 kern_return_t kr=host_processor_info(host,PROCESSOR_CPU_LOAD_INFO,&n,&data,&count);
 mach_port_deallocate(mach_task_self(),host);
 if(kr!=KERN_SUCCESS) return -EIO;
 int limit=(int)n<capacity?(int)n:capacity;
 if(count<n*CPU_STATE_MAX) limit=0;
 for(int i=0;i<limit;i++) {
  integer_t *t=data+i*CPU_STATE_MAX;
  buffer[i]=(PBHWCore){(uint32_t)t[CPU_STATE_USER],(uint32_t)t[CPU_STATE_SYSTEM],(uint32_t)t[CPU_STATE_IDLE],(uint32_t)t[CPU_STATE_NICE]};
 }
 vm_deallocate(mach_task_self(),(vm_address_t)data,(vm_size_t)count*sizeof(integer_t));
 return limit>0?limit:-EIO;
}

int pb_hw_interfaces(PBHWInterface *buffer, int capacity) {
 if(!buffer || capacity<=0) return -EINVAL;
 int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0}; size_t length=0;
 if(sysctl(mib,6,NULL,&length,NULL,0)!=0) return -errno;
 if(length==0) return 0;
 char *data=malloc(length); if(!data) return -ENOMEM;
 if(sysctl(mib,6,data,&length,NULL,0)!=0) { int e=errno; free(data); return -e; }
 int n=0;
 for(char *p=data,*end=data+length;p+sizeof(struct if_msghdr)<=end;) {
  struct if_msghdr *h=(struct if_msghdr *)p;
  if(!h->ifm_msglen || p+h->ifm_msglen>end) break;
  if(h->ifm_type==RTM_IFINFO2 && h->ifm_msglen>=sizeof(struct if_msghdr2) && n<capacity) {
   struct if_msghdr2 *m=(struct if_msghdr2 *)p;
   char name[IFNAMSIZ]={0};
   if(if_indextoname(m->ifm_index,name)) {
    PBHWInterface *v=&buffer[n++]; memset(v,0,sizeof(*v)); strlcpy(v->name,name,sizeof(v->name));
    v->active=(m->ifm_flags&IFF_UP) && (m->ifm_flags&IFF_RUNNING);
    v->received=m->ifm_data.ifi_ibytes; v->sent=m->ifm_data.ifi_obytes;
   }
  }
  p+=h->ifm_msglen;
 }
 free(data);
 struct ifaddrs *addresses=NULL;
 if(getifaddrs(&addresses)==0) {
  for(struct ifaddrs *p=addresses;p;p=p->ifa_next) {
   if(!p->ifa_addr || !p->ifa_name) continue;
   int family=p->ifa_addr->sa_family;
   if(family!=AF_INET && family!=AF_INET6) continue;
   for(int i=0;i<n;i++) if(strcmp(buffer[i].name,p->ifa_name)==0) {
    // Prefer IPv4. Retain one IPv6 address when no IPv4 is assigned.
    if(family==AF_INET || !buffer[i].address[0]) {
     void *src=family==AF_INET?(void *)&((struct sockaddr_in *)p->ifa_addr)->sin_addr:(void *)&((struct sockaddr_in6 *)p->ifa_addr)->sin6_addr;
     inet_ntop(family,src,buffer[i].address,sizeof(buffer[i].address));
    }
   }
  }
  freeifaddrs(addresses);
 }
 return n;
}

int pb_hw_volumes(PBHWVolume *buffer, int capacity) {
 if(!buffer || capacity<=0) return -EINVAL;
 // MNT_NOWAIT uses the kernel's cached mount statistics, including network mounts.
 int count=getfsstat(NULL,0,MNT_NOWAIT); if(count<0) return -errno;
 int slots=count+8;
 struct statfs *mounts=calloc((size_t)slots,sizeof(*mounts)); if(!mounts) return -ENOMEM;
 count=getfsstat(mounts,slots*(int)sizeof(*mounts),MNT_NOWAIT);
 if(count<0) { int e=errno; free(mounts); return -e; }
 if(count>slots) count=slots;
 int n=0;
 for(int i=0;i<count && n<capacity;i++) {
  struct statfs *s=&mounts[i];
  if((s->f_flags&MNT_DONTBROWSE) && strcmp(s->f_mntonname,"/")!=0) continue;
  if(s->f_blocks==0 || s->f_bsize==0 || strcmp(s->f_fstypename,"autofs")==0) continue;
  PBHWVolume *v=&buffer[n++]; memset(v,0,sizeof(*v));
  strlcpy(v->path,s->f_mntonname,sizeof(v->path)); strlcpy(v->source,s->f_mntfromname,sizeof(v->source));
  v->total=s->f_blocks*(uint64_t)s->f_bsize;
  v->available=s->f_bavail*(uint64_t)s->f_bsize; v->removable=(s->f_flags&MNT_REMOVABLE)!=0;
 }
 free(mounts); return n;
}

int pb_hw_pressure(int *level) {
 size_t size=sizeof(*level); if(!level) return EINVAL;
 return sysctlbyname("kern.memorystatus_vm_pressure_level",level,&size,NULL,0)==0?0:errno;
}

// Read-only AppleSMC user-client ABI. No fan mode, target, power or other writes.
// Apple does not document this ABI. Every response is size/status/type checked.
typedef struct { uint8_t major,minor,build,reserved; uint16_t release; } PBHWVersion;
typedef struct { uint16_t version,length; uint32_t cpu,gpu,memory; } PBHWLimit;
typedef struct { uint32_t size,type; uint8_t attributes; } PBHWKeyInfo;
typedef struct {
 uint32_t key; PBHWVersion version; PBHWLimit limits; PBHWKeyInfo info;
 uint8_t result,status,command; uint32_t index; uint8_t bytes[32];
} PBHWSMCData;
_Static_assert(sizeof(PBHWSMCData)==80,"AppleSMC wire structure must be 80 bytes");
static uint32_t hw_fourcc(const char *s) {
 return (uint32_t)(uint8_t)s[0]<<24|(uint32_t)(uint8_t)s[1]<<16|(uint32_t)(uint8_t)s[2]<<8|(uint8_t)s[3];
}
static uint32_t hw_call(uint32_t connection, PBHWSMCData *input, PBHWSMCData *output) {
 size_t size=sizeof(*output); memset(output,0,sizeof(*output));
 kern_return_t kr=IOConnectCallStructMethod(connection,2,input,sizeof(*input),output,&size);
 if(kr!=KERN_SUCCESS) return kr;
 if(size!=sizeof(*output)) return kIOReturnBadArgument;
 if(output->result==0x84) return kIOReturnNotFound;
 return output->result==0?0:kIOReturnError;
}
uint32_t pb_hw_smc_open(uint32_t *error) {
 io_service_t service=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
 if(!service) { if(error) *error=kIOReturnNotFound; return 0; }
 io_connect_t connection=0;
 kern_return_t kr=IOServiceOpen(service,mach_task_self(),0,&connection); IOObjectRelease(service);
 if(error) *error=kr; return kr==KERN_SUCCESS?connection:0;
}
void pb_hw_smc_close(uint32_t connection) { if(connection) IOServiceClose(connection); }
uint32_t pb_hw_smc_key(uint32_t connection, uint32_t index, char *key) {
 if(!connection || !key) return kIOReturnBadArgument;
 PBHWSMCData input={0},output={0}; input.command=8; input.index=index;
 uint32_t error=hw_call(connection,&input,&output); if(error) return error;
 key[0]=output.key>>24; key[1]=output.key>>16; key[2]=output.key>>8; key[3]=output.key; key[4]=0; return 0;
}
uint32_t pb_hw_smc_read(uint32_t connection, const char *key, double *value) {
 if(!connection || !key || strlen(key)!=4 || !value) return kIOReturnBadArgument;
 PBHWSMCData input={0},output={0}; input.key=hw_fourcc(key); input.command=9;
 uint32_t error=hw_call(connection,&input,&output); if(error) return error;
 PBHWKeyInfo info=output.info;
 if(!info.size || info.size>32) return kIOReturnBadArgument;
 // Temperature-looking control/status keys are not temperature measurements.
 if(key[0]=='T' && info.type!=hw_fourcc("flt ") && info.type!=hw_fourcc("sp78")) return kIOReturnUnsupported;
 input.info.size=info.size; input.command=5;
 error=hw_call(connection,&input,&output); if(error) return error;
 uint32_t raw=((uint32_t)output.bytes[0]<<8)|output.bytes[1]; double decoded;
 if(info.type==hw_fourcc("flt ") && info.size==4) { float f; memcpy(&f,output.bytes,4); decoded=f; }
 else if(info.type==hw_fourcc("sp78") && info.size==2) decoded=(int16_t)raw/256.0;
 else if(info.type==hw_fourcc("fpe2") && info.size==2) decoded=raw/4.0;
 else if(info.type==hw_fourcc("ui8 ") && info.size==1) decoded=output.bytes[0];
 else if(info.type==hw_fourcc("ui16") && info.size==2) decoded=raw;
 else if(info.type==hw_fourcc("ui32") && info.size==4) decoded=((uint32_t)output.bytes[0]<<24)|((uint32_t)output.bytes[1]<<16)|((uint32_t)output.bytes[2]<<8)|output.bytes[3];
 else return kIOReturnUnsupported;
 if(!isfinite(decoded)) return kIOReturnBadArgument;
 *value=decoded; return 0;
}
