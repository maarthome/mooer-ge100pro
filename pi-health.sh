#!/bin/bash
# ---------------------------------------------------------------------------
# pi-health.sh - snapshot of why a Raspberry Pi 5 (Debian trixie) might be
# reacting slowly. Works on a plain Pi, a Zynthian, a pi-Stomp or a PiPedal:
# the audio stack is detected, not assumed.
#
# Run it twice: once while it feels slow, once while it feels fine, and
# compare. Nothing here changes the system; it only reads.
#
#   ./pi-health.sh                    print a report
#   ./pi-health.sh --log              also save it under ~/pi-health/
#   ./pi-health.sh --watch 60         sample load/memory/xruns every 2s for 60s
#   ./pi-health.sh --service NAME     add a systemd unit to watch (repeatable)
# ---------------------------------------------------------------------------

LOG=0
WATCH=0
EXTRA_UNITS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --log) LOG=1 ;;
        --watch) WATCH="${2:-60}"; shift ;;
        --service) [ -n "$2" ] && EXTRA_UNITS+=("$2"); shift ;;
        -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    esac
    shift
done

have() { command -v "$1" >/dev/null 2>&1; }
hdr() { printf '\n=== %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((60 - ${#1}))))"; }

# Audio hosts worth reading logs from. Only the ones actually installed are kept.
CANDIDATES=(zynthian mod-ala-pi-stomp mod-host mod-ui pipedald jack jackd
            jack_control pipewire pipewire-pulse wireplumber)
UNITS=()
for u in "${CANDIDATES[@]}" "${EXTRA_UNITS[@]}"; do
    systemctl list-unit-files "$u.service" >/dev/null 2>&1 &&
        systemctl cat "$u.service" >/dev/null 2>&1 && UNITS+=("$u")
done

# Count XRUNs across every detected unit plus the kernel ring buffer.
xruns_since() {
    local since="$1" n=0 u
    for u in "${UNITS[@]}"; do
        n=$(( n + $(journalctl -u "$u" --since "$since" 2>/dev/null | grep -ci xrun) ))
    done
    echo "$n"
}

report() {

printf 'pi-health  %s  on %s\n' "$(date '+%F %T %Z')" "$(hostname)"
if [ -r /sys/firmware/devicetree/base/model ]; then
    printf 'board:  %s\n' "$(tr -d '\0' < /sys/firmware/devicetree/base/model)"
fi
printf 'os:     %s\n' "$( . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" )"
printf 'kernel: %s\n' "$(uname -rm)"
if [ ${#UNITS[@]} -gt 0 ]; then
    printf 'audio:  %s\n' "${UNITS[*]}"
else
    printf 'audio:  no known audio service found (pass --service NAME to add one)\n'
fi

hdr "LOAD AND UPTIME"
uptime
echo "cores: $(nproc)"

hdr "TEMPERATURE / THROTTLING"
if have vcgencmd; then
    vcgencmd measure_temp
    t=$(vcgencmd get_throttled | cut -d= -f2)
    echo "get_throttled=$t"
    v=$((t))
    [ $((v & 0x1))     -ne 0 ] && echo "  NOW: under-voltage"
    [ $((v & 0x2))     -ne 0 ] && echo "  NOW: ARM frequency capped"
    [ $((v & 0x4))     -ne 0 ] && echo "  NOW: throttled"
    [ $((v & 0x8))     -ne 0 ] && echo "  NOW: soft temperature limit"
    [ $((v & 0x10000)) -ne 0 ] && echo "  SINCE BOOT: under-voltage occurred"
    [ $((v & 0x20000)) -ne 0 ] && echo "  SINCE BOOT: ARM frequency capped"
    [ $((v & 0x40000)) -ne 0 ] && echo "  SINCE BOOT: throttling occurred"
    [ $((v & 0x80000)) -ne 0 ] && echo "  SINCE BOOT: soft temperature limit reached"
    [ "$v" -eq 0 ] && echo "  clean - no throttling, power is fine"
elif [ -r /sys/class/thermal/thermal_zone0/temp ]; then
    awk '{printf "temp=%.1f'"'"'C (no vcgencmd, so no throttling flags)\n", $1/1000}' \
        /sys/class/thermal/thermal_zone0/temp
else
    echo "no temperature source (install raspi-utils for vcgencmd)"
fi
echo -n "governor: "; cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "?"
echo -n "cpu MHz:  "; awk '{printf "%.0f\n", $1/1000}' /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo "?"

hdr "MEMORY AND SWAP"
free -h
echo
echo "swap in use by process (top 10):"
for f in /proc/[0-9]*/status; do
    awk '/^Name:/{n=$2} /^VmSwap:/{if ($2+0 > 0) printf "%8d kB  %s\n", $2, n}' "$f" 2>/dev/null
done | sort -rn | head -10
echo "(empty list = nothing is swapped out, which is what you want)"

hdr "TOP CPU"
ps -eo pcpu,pmem,rss,etime,comm --sort=-pcpu | head -12

hdr "TOP MEMORY"
ps -eo pmem,rss,pcpu,comm --sort=-rss | head -8

hdr "STORAGE"
df -h -x tmpfs -x devtmpfs -x squashfs 2>/dev/null | grep -v '^Filesystem.*loop'
echo
echo "root device:"
root=$(findmnt -no SOURCE / 2>/dev/null)
echo "  / is on ${root:-?}"
case "$root" in
    /dev/mmcblk*) echo "  (SD card - the usual bottleneck on a Pi)" ;;
    /dev/nvme*)   echo "  (NVMe - fast; I/O wait here means something is really busy)" ;;
    /dev/sd*)     echo "  (USB or SATA)" ;;
esac
echo
echo "largest directories in \$HOME (top 5):"
du -xh -d1 "$HOME" 2>/dev/null | sort -rh | head -6

hdr "I/O WAIT (5 samples, 1s apart)"
if have vmstat; then
    vmstat 1 5
    echo "wa = waiting on storage;  si/so = swapping (both should stay 0)"
else
    echo "vmstat not available (sudo apt-get install -y procps)"
fi

hdr "AUDIO ENGINE"
ps -eo pid,pcpu,comm,args --sort=-pcpu |
    grep -E "[j]ackd|[p]ipewire|[m]od-host|[p]ipedald|[z]ynthian" | head -6
if have jack_cpu_load; then echo -n "jack dsp load: "; timeout 5 jack_cpu_load 2>/dev/null | head -1; fi
if have pw-top; then echo -n "pipewire quantum: "; timeout 3 pw-metadata -n settings 2>/dev/null |
    grep -i "clock.force-quantum\|clock.quantum" | head -2; fi
for c in /zynthian/config/zynthian_envars.sh /etc/default/jackd; do
    [ -r "$c" ] && grep -n "JACKD_OPTIONS\|JACK_OPTS" "$c" 2>/dev/null
done

hdr "AUDIO: XRUNS"
if [ ${#UNITS[@]} -gt 0 ]; then
    for w in "-10 min" "-1 hour" "-1 day"; do
        printf '  last %-8s %s\n' "${w#-}" "$(xruns_since "$w")"
    done
    echo "  (summed over: ${UNITS[*]})"
else
    echo "  no audio service detected - nothing to count"
fi

hdr "KERNEL COMPLAINTS (2 days)"
# Real faults only. A plain mention of mmcblk/nvme is normal boot chatter.
k=$(journalctl -k --since "-2 days" 2>/dev/null | grep -i -E \
    "under-volt|undervoltage|throttl|oom-kill|out of memory|I/O error|\
ext4-fs error|ext4-fs warning|mmc[0-9].*(error|timeout|reset)|\
nvme.*(error|timeout|reset|controller is down)" | tail -15)
if [ -n "$k" ]; then echo "$k"
else echo "  clean - no storage errors, no out-of-memory kills, no under-voltage"; fi

hdr "SERVICE ERRORS (1 day)"
# Kernel messages have their own section above; skip them here.
e=$(journalctl --since "-1 day" -p err --no-pager 2>/dev/null | grep -v " kernel: " | tail -15)
if [ -n "$e" ]; then echo "$e"; else echo "  none"; fi

hdr "RUNNING SERVICES"
systemctl list-units --type=service --state=running --no-pager --no-legend 2>/dev/null | awk '{print "  " $1}'

hdr "WHAT TO LOOK FOR"
cat <<'EOT'
  swap in use + low free      -> memory pressure; storage becomes the bottleneck
  wa high in vmstat           -> I/O wait; storage is the bottleneck
  get_throttled not 0x0       -> power supply or heat
  XRUN count rising           -> audio buffer too small for the current load
  mmc / nvme / I/O errors     -> the storage device itself is failing
  nothing unusual anywhere    -> look at what you were doing: preset scans and
                                 DSP-emulator plugins load the Pi hard
EOT
}

if [ "$WATCH" != "0" ]; then
    echo "sampling every 2s for ${WATCH}s - Ctrl-C to stop"
    printf '%-9s %-6s %-8s %-8s %-6s %s\n' TIME LOAD FREE-MEM SWAP-USED XRUN TEMP
    end=$(( $(date +%s) + WATCH ))
    last=$(xruns_since "-1 min")
    while [ "$(date +%s)" -lt "$end" ]; do
        l=$(awk '{print $1}' /proc/loadavg)
        m=$(free -m | awk '/^Mem:/{print $7"M"}')
        s=$(free -m | awk '/^Swap:/{print $3"M"}')
        x=$(xruns_since "-1 min")
        if have vcgencmd; then t=$(vcgencmd measure_temp 2>/dev/null | cut -d= -f2)
        else t=$(awk '{printf "%.1f'"'"'C\n", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null); fi
        printf '%-9s %-6s %-8s %-8s %-6s %s\n' "$(date +%T)" "$l" "$m" "$s" "$((x - last))" "${t:-?}"
        last=$x
        sleep 2
    done
    exit 0
fi

if [ "$LOG" = "1" ]; then
    d="$HOME/pi-health"
    mkdir -p "$d"
    f="$d/health-$(date +%Y%m%d-%H%M%S).txt"
    report | tee "$f"
    echo
    echo "saved to $f"
else
    report
fi
