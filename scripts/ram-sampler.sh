#!/bin/sh
# Read-only, no process signals or configuration changes. Output contains no argv or endpoints.
set -eu
LC_ALL=C; export LC_ALL
duration="${1:-120}"; interval="${2:-0.5}"
case "$duration" in ""|*[!0-9]*) exit 64;; esac
[ "$duration" -ge 1 ] && [ "$duration" -le 1800 ] || exit 64
case "$interval" in 0.25|0.5|1|2) ;; *) exit 64;; esac
now(){ read -r value rest </proc/uptime; printf "%s\n" "$value"; }
started=$(now); deadline=$(( ${started%%.*} + duration ))
printf "kind\tuptime_s\trole\tpid\tppid\tstart_ticks\tRSS_KiB\tHWM_KiB\tRssAnon_KiB\tRssFile_KiB\tPSS_KiB\tPrivateClean_KiB\tPrivateDirty_KiB\tThreads\tMemAvailable_KiB\tMemFree_KiB\tCached_KiB\tShmem_KiB\tSlab_KiB\tSReclaimable_KiB\tKernelStack_KiB\tPageTables_KiB\n"
last_pss=-1; warned=0; below=0
while :; do
  stamp=$(now); second="${stamp%%.*}"; [ "$second" -lt "$deadline" ] || break
  mem=$(awk -v t="$stamp" 'BEGIN{OFS="\t"} /^MemAvailable:/ {a=$2} /^MemFree:/ {f=$2} /^Cached:/ {c=$2} /^Shmem:/ {s=$2} /^Slab:/ {l=$2} /^SReclaimable:/ {r=$2} /^KernelStack:/ {k=$2} /^PageTables:/ {p=$2} END{if(a=="")exit 1; print a,f,c,s,l,r,k,p}' /proc/meminfo)
  available="${mem%%	*}"
  printf "system\t%s\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t%s\n" "$stamp" "$mem"
  if [ "$available" -lt 51200 ] && [ "$warned" = 0 ]; then echo "STOP TEST: MemAvailable below 50 MiB (early stop; required floor 40 MiB)" >&2; warned=1; fi
  if [ "$available" -lt 40960 ]; then echo "FAIL: MemAvailable below 40 MiB" >&2; below=1; fi
  pss=0; if [ "$second" != "$last_pss" ]; then pss=1; last_pss="$second"; fi
  for proc in /proc/[0-9]*; do
    [ -r "$proc/comm" ] || continue
    IFS= read -r comm <"$proc/comm" 2>/dev/null || continue
    case "$comm" in
      xvcore*|sing-box*|xray) role=core;;
      curl|wget|uclient-fetch|speedtest*) role=download;;
      vless-node-cura*) role=curator;;
      sh|ash|bash|lua|lua5.1|busybox)
        # Match locally, do not write cmdline to output. The parent PID is also recorded.
        args=$(tr "\000" " " <"$proc/cmdline" 2>/dev/null) || continue
        case "$args" in *"/usr/libexec/vless-node-curator"*) role=curator;; *) continue;; esac;;
      *) continue;;
    esac
    pid="${proc##*/}"
    start=$(awk '{sub(/^.*\) /,"");print $20}' "$proc/stat" 2>/dev/null) || continue
    [ -n "$start" ] || continue
    # smaps_rollup can be unavailable on OpenWrt; use "-" rather than fake zero.
    set -- "$proc/status"; [ "$pss" = 0 ] || [ ! -r "$proc/smaps_rollup" ] || set -- "$@" "$proc/smaps_rollup"
    data=$(awk 'BEGIN{OFS="\t";pp=r=h=a=f=p=pc=pd=th="-"} /^PPid:/ {pp=$2} /^VmRSS:/ {r=$2} /^VmHWM:/ {h=$2} /^RssAnon:/ {a=$2} /^RssFile:/ {f=$2} /^Pss:/ {p=$2} /^Private_Clean:/ {pc=$2} /^Private_Dirty:/ {pd=$2} /^Threads:/ {th=$2} END{if(pp=="-")exit 1;print pp,r,h,a,f,p,pc,pd,th}' "$@" 2>/dev/null) || continue
    pp="${data%%	*}"; rest="${data#*	}"
    # Reject a reused PID, do not misattribute its sampled data.
    again=$(awk '{sub(/^.*\) /,"");print $20}' "$proc/stat" 2>/dev/null) || continue
    [ "$start" = "$again" ] || continue
    printf "process\t%s\t%s\t%s\t%s\t%s\t%s\t-\t-\t-\t-\t-\t-\t-\t-\n" "$stamp" "$role" "$pid" "$pp" "$start" "$rest"
  done
  [ "$below" = 0 ] || exit 42
  sleep "$interval"
done
exit 0
