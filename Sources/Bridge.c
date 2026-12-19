#include "Bridge.h"
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/sysctl.h>
#include <sys/proc.h>
#include <sys/statvfs.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <stdlib.h>
#include <signal.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <util.h>
#include <termios.h>
#include <fcntl.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
int pb_openpty(int *master, int *slave) {
 if(openpty(master,slave,NULL,NULL,NULL)!=0) return errno;
 fcntl(*master,F_SETFL,fcntl(*master,F_GETFL)|O_NONBLOCK);
 fcntl(*master,F_SETFD,FD_CLOEXEC); fcntl(*slave,F_SETFD,FD_CLOEXEC);
 struct termios t; if(tcgetattr(*slave,&t)==0) { cfmakeraw(&t); tcsetattr(*slave,TCSANOW,&t); }
 return 0;
}
int pb_pids(int32_t *buffer, int capacity) { return proc_listallpids(buffer, capacity * sizeof(int32_t)); }
int pb_process_identity(int32_t pid, PBProcess *out) {
 memset(out, 0, sizeof(*out)); out->pid=pid;
 struct proc_bsdinfo b={0};
 if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof(b)) == sizeof(b)) {
  out->identity_ok=1; out->uid=b.pbi_uid; out->flags=b.pbi_flags;
  out->start_sec=b.pbi_start_tvsec; out->start_usec=b.pbi_start_tvusec;
  strlcpy(out->name, b.pbi_name[0]?b.pbi_name:b.pbi_comm, sizeof(out->name));
 }
 return out->identity_ok;
}
int pb_process(int32_t pid, PBProcess *out) {
 pb_process_identity(pid,out);
 if (!out->name[0]) proc_name(pid, out->name, sizeof(out->name));
 if (!out->name[0]) {
  int mib[]={CTL_KERN,KERN_PROC,KERN_PROC_PID,pid}; struct kinfo_proc k={0}; size_t sz=sizeof(k);
  if(sysctl(mib,4,&k,&sz,NULL,0)==0 && sz==sizeof(k)) {
   strlcpy(out->name,k.kp_proc.p_comm,sizeof(out->name)); out->uid=k.kp_eproc.e_ucred.cr_uid;
  }
 }
 proc_pidpath(pid, out->path, sizeof(out->path));
 struct rusage_info_v2 r={0};
 if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r)==0) {
  out->usage_ok=1;
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  out->cpu_ns=(uint64_t)(((__uint128_t)r.ri_user_time+r.ri_system_time)*tb.numer/tb.denom);
  out->memory=r.ri_phys_footprint; out->read_bytes=r.ri_diskio_bytesread; out->write_bytes=r.ri_diskio_byteswritten;
 } else out->usage_error=errno;
 return out->identity_ok || out->usage_ok || out->name[0];
}
int pb_system(PBSystem *out) {
 memset(out,0,sizeof(*out)); out->battery=-1;
 host_cpu_load_info_data_t cpu; mach_msg_type_number_t count=HOST_CPU_LOAD_INFO_COUNT;
 mach_port_t host=mach_host_self();
 if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu,&count)==KERN_SUCCESS) {
  out->cpu_user=cpu.cpu_ticks[CPU_STATE_USER]; out->cpu_system=cpu.cpu_ticks[CPU_STATE_SYSTEM];
  out->cpu_idle=cpu.cpu_ticks[CPU_STATE_IDLE]; out->cpu_nice=cpu.cpu_ticks[CPU_STATE_NICE];
 }
 size_t len=sizeof(out->memory_total); sysctlbyname("hw.memsize",&out->memory_total,&len,NULL,0);
 vm_statistics64_data_t vm; count=HOST_VM_INFO64_COUNT;
 if(host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&vm,&count)==KERN_SUCCESS) {
  vm_size_t page=0; host_page_size(host,&page);
  out->memory_used=(vm.active_count+vm.wire_count+vm.compressor_page_count)* (uint64_t)page;
  out->memory_compressed=vm.compressor_page_count*(uint64_t)page;
 }
 mach_port_deallocate(mach_task_self(),host);
 struct xsw_usage swap={0}; len=sizeof(swap); if(sysctlbyname("vm.swapusage",&swap,&len,NULL,0)==0) out->memory_swap=swap.xsu_used;
 int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0}; size_t netlen=0;
 if(sysctl(mib,6,NULL,&netlen,NULL,0)==0 && netlen>0) {
  char *data=malloc(netlen);
  if(data && sysctl(mib,6,data,&netlen,NULL,0)==0) {
   char *end=data+netlen;
   for(char *p=data;p+sizeof(struct if_msghdr)<=end;) {
    struct if_msghdr *h=(struct if_msghdr *)p;
    if(!h->ifm_msglen || p+h->ifm_msglen>end) break;
    if(h->ifm_type==RTM_IFINFO2 && h->ifm_msglen>=sizeof(struct if_msghdr2)) {
     struct if_msghdr2 *m=(struct if_msghdr2 *)p; char name[IFNAMSIZ]={0};
     if(if_indextoname(m->ifm_index,name) && strncmp(name,"en",2)==0 && (m->ifm_flags&IFF_UP)) {
      out->net_in+=m->ifm_data.ifi_ibytes; out->net_out+=m->ifm_data.ifi_obytes; out->net_ok=1;
     }
    } p+=h->ifm_msglen;
   }
  } free(data);
 }
 struct statvfs disk; if(statvfs("/System/Volumes/Data",&disk)==0) {
  out->storage_total=disk.f_blocks*(uint64_t)disk.f_frsize; out->storage_free=disk.f_bavail*(uint64_t)disk.f_frsize;
 }
 CFTypeRef info=IOPSCopyPowerSourcesInfo();
 if(info) {
  CFArrayRef list=IOPSCopyPowerSourcesList(info);
  if(list) {
   for(CFIndex i=0;i<CFArrayGetCount(list);i++) {
    CFDictionaryRef d=IOPSGetPowerSourceDescription(info,CFArrayGetValueAtIndex(list,i));
    if(!d) continue;
    CFStringRef type=CFDictionaryGetValue(d,CFSTR(kIOPSTypeKey));
    if(!type || !CFEqual(type,CFSTR(kIOPSInternalBatteryType))) continue;
    int cur=0,max=0;
    CFNumberRef c=CFDictionaryGetValue(d,CFSTR(kIOPSCurrentCapacityKey)), m=CFDictionaryGetValue(d,CFSTR(kIOPSMaxCapacityKey));
    if(c&&m) { CFNumberGetValue(c,kCFNumberIntType,&cur); CFNumberGetValue(m,kCFNumberIntType,&max); if(max>0) out->battery=(double)cur/max; }
    CFBooleanRef charging=CFDictionaryGetValue(d,CFSTR(kIOPSIsChargingKey)); out->battery_charging=charging&&CFBooleanGetValue(charging);
    CFStringRef state=CFDictionaryGetValue(d,CFSTR(kIOPSPowerSourceStateKey));
    out->battery_on_battery=state&&CFEqual(state,CFSTR(kIOPSBatteryPowerValue));
   } CFRelease(list);
  } CFRelease(info);
 }
 return 1;
}
int pb_signal(const PBProcess *expected, int force) {
 // Reject all protected identities and compare a fresh snapshot before obtaining an identity-bound token.
 PBProcess live; pb_process(expected->pid,&live);
 if(!expected->identity_ok || !live.identity_ok || live.pid<=1 || live.pid==getpid() || live.uid==0 || live.uid!=getuid() || (live.flags&PROC_FLAG_SYSTEM)) return EPERM;
 if(live.uid!=expected->uid || live.start_sec!=expected->start_sec || live.start_usec!=expected->start_usec) return ESRCH;
 // task_name_for_pid grants no memory access. Its audit token identifies the process incarnation.
 mach_port_t task=MACH_PORT_NULL;
 kern_return_t kr=task_name_for_pid(mach_task_self(),live.pid,&task);
 if(kr!=KERN_SUCCESS) return EPERM;
 audit_token_t token={0}; mach_msg_type_number_t n=TASK_AUDIT_TOKEN_COUNT;
 kr=task_info(task,TASK_AUDIT_TOKEN,(task_info_t)&token,&n);
 mach_port_deallocate(mach_task_self(),task);
 if(kr!=KERN_SUCCESS || (int32_t)token.val[5]!=live.pid || token.val[1]!=live.uid) return EPERM;
 PBProcess again; pb_process(live.pid,&again);
 if(!again.identity_ok || again.uid!=live.uid || again.start_sec!=live.start_sec || again.start_usec!=live.start_usec) return ESRCH;
 return proc_signal_with_audittoken(&token,force?SIGKILL:SIGTERM);
}
