#!/bin/bash
###############################################################################
# Exadata Cell (Storage) Node Health Check Script
#
# Run this as root (or celladmin, where noted) ON the cell node itself.
# It gathers cellsrv/service status, disk/griddisk/flashcache health,
# alerts, metrics, and basic OS-level checks into a single log file.
#
# Usage:
#   ./exadata_cell_healthcheck.sh
#
###############################################################################

# ---- Config -----------------------------------------------------------------
HOSTNAME=$(hostname)
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
OUTDIR="/tmp/cell_healthcheck"
LOGFILE="${OUTDIR}/${HOSTNAME}_cellcheck_${TIMESTAMP}.log"

mkdir -p "$OUTDIR"

# ---- Helper -------------------------------------------------------------
section() {
    echo "" | tee -a "$LOGFILE"
    echo "===============================================================" | tee -a "$LOGFILE"
    echo " $1" | tee -a "$LOGFILE"
    echo "===============================================================" | tee -a "$LOGFILE"
}

run() {
    # $1 = description, $2 = command
    echo "" | tee -a "$LOGFILE"
    echo "--- $1 ---" | tee -a "$LOGFILE"
    echo "\$ $2" | tee -a "$LOGFILE"
    eval "$2" >> "$LOGFILE" 2>&1
    if [ $? -ne 0 ]; then
        echo ">>> WARNING: command returned non-zero exit code" | tee -a "$LOGFILE"
    fi
}

echo "Exadata Cell Node Health Check - $HOSTNAME - $TIMESTAMP" | tee "$LOGFILE"

###############################################################################
section "1. Cell Services Status"
###############################################################################
run "Cell services status (cellsrv, ms, rs)"       "cellcli -e list cell detail"
run "Service check (RPM style)"                    "service celld status 2>/dev/null || /opt/oracle/cell/cellsrv/bin/cellrssrm -stat 2>/dev/null"
run "Cellsrv process check"                        "ps -ef | grep -E 'cellsrv|cellrsomt|ms-odl|rs.jar' | grep -v grep"

###############################################################################
section "2. Cell Disk Status"
###############################################################################
run "List all cell disks with status"              "cellcli -e list celldisk attributes name,status,errorCount"
run "List cell disks NOT normal"                    "cellcli -e list celldisk where status != normal"

###############################################################################
section "3. Grid Disk Status"
###############################################################################
run "List all grid disks with status"               "cellcli -e list griddisk attributes name,status,asmmodestatus,asmdeactivationoutcome"
run "List grid disks NOT online/active"             "cellcli -e list griddisk where asmmodestatus != ONLINE"
run "List grid disks NOT active status"             "cellcli -e list griddisk where status != active"

###############################################################################
section "4. Physical Disk Status"
###############################################################################
run "List physical disks with status"               "cellcli -e list physicaldisk attributes name,status,disktype"
run "List physical disks NOT normal"                 "cellcli -e list physicaldisk where status != normal"

###############################################################################
section "5. Flash Disk / Flash Cache / Flash Log"
###############################################################################
run "List flash disks"                               "cellcli -e list physicaldisk where disktype=flashdisk attributes name,status"
run "List flash cache status"                        "cellcli -e list flashcache detail"
run "List flash log status"                          "cellcli -e list flashlog detail"
run "List LUNs not normal"                            "cellcli -e list lun where status != normal"

###############################################################################
section "6. Cell Alerts"
###############################################################################
run "Open (non-clear) alerts"                        "cellcli -e list alerthistory where examinedBy = \\'\\' and severity != clear"
run "Last 20 alert history entries"                  "cellcli -e list alerthistory attributes alertSequenceID,alertShortName,alertType,alertMessage,beginTime | tail -20"

###############################################################################
section "7. Key Metrics (current)"
###############################################################################
run "CPU utilization"                                "cellcli -e list metriccurrent attributes name,metricValue where name = CL_CPUT"
run "IORM active flag"                               "cellcli -e list metriccurrent attributes name,metricValue where name = CL_IORMBUSY"
run "Cell disk small I/O errors (interconnect/HDD)"  "cellcli -e list metriccurrent where name like \\'.*_ERRS.*\\'"

###############################################################################
section "8. IORM / Resource Plan"
###############################################################################
run "IORM plan status"                               "cellcli -e list iormplan detail"

###############################################################################
section "9. Cell / Software / Patch Version"
###############################################################################
run "imageinfo (cell software version)"              "imageinfo 2>/dev/null"
run "imagehistory (patch history)"                   "imagehistory 2>/dev/null | tail -20"

###############################################################################
section "10. OS-Level Checks"
###############################################################################
run "Uptime & load average"                          "uptime"
run "Disk space usage"                               "df -h"
run "Memory usage"                                   "free -h"
run "Multipath status (if used)"                     "multipath -ll 2>/dev/null"
run "Network interface status"                        "ip -br addr 2>/dev/null || ifconfig -a"
run "InfiniBand / RoCE link status"                    "ibstat 2>/dev/null || show ib_status 2>/dev/null"
run "Recent kernel errors"                             "dmesg -T 2>/dev/null | grep -iE 'error|fail' | tail -30"
run "NTP / chrony sync status"                          "chronyc tracking 2>/dev/null || ntpstat 2>/dev/null"
run "Hardware sensor / SEL check via ILOM (if ipmitool present)"  "ipmitool sel list 2>/dev/null | tail -20"

###############################################################################
section "11. Cell Alert / Metric History Thresholds Summary"
###############################################################################
run "Cell disk I/O errors (last 24h implied by metric history)"  "cellcli -e list metrichistory where name like \\'.*ERRS.*\\' and collectionTime > \\'$(date -d \"-1 day\" +%Y-%m-%dT%H:%M:%S)\\'"

echo "" | tee -a "$LOGFILE"
echo "Health check complete. Full log saved to: $LOGFILE"
echo ""
echo "Quick summary of potential issues found (grep for WARNING/error/critical):"
grep -iE "warning|critical|error|down|failed|poor" "$LOGFILE" | grep -v "^\\$" | sort -u | head -50
