#!/bin/bash
# ============================================================================
#  Debian 压力测试主脚本
#  用途：CPU(mprime) + 内存(stressapptest) + 磁盘(fio) + 网卡(iperf3) 并发压测
#  用法：./stress.sh <EUTNO> <run_time> [iperf_port_pairs]
#  示例：./stress.sh eut1 3600 ens1f0-ens1f1,ens2f0-ens2f1
# ============================================================================

set -e

# ===== 参数检查 =====
if [[ -z "$1" || -z "$2" ]]; then
    echo "Usage: $0 <EUTNO> <run_time_seconds> [iperf_port_pairs]"
    echo ""
    echo "  EUTNO:             被测设备编号，如 eut1"
    echo "  run_time_seconds:  压测总时长(秒)，如 3600"
    echo "  iperf_port_pairs:  (可选) iperf3 网口对，如 ens1f0-ens1f1,ens2f0-ens2f1"
    echo ""
    echo "Example:"
    echo "  $0 eut1 3600"
    echo "  $0 eut1 3600 ens1f0-ens1f1,ens2f0-ens2f1"
    exit 1
fi

EUTNO=$1
run_time=$2
iperf_pairs=$3

file_dir=$(cd "$(dirname "$0")" && pwd)
times=$(date "+%Y-%m-%d_%H:%M:%S")
prefix=$(date "+%m%d")

# 创建日志目录
if [[ ! -d "${file_dir}/${EUTNO}-log" ]]; then
    mkdir "${file_dir}/${EUTNO}-log"
fi
log_path="${file_dir}/${EUTNO}-log"

echo "============================================"
echo "  Debian Stress Test"
echo "  EUT:       $EUTNO"
echo "  Run time:  ${run_time}s"
echo "  Log path:  $log_path"
echo "  Start at:  $times"
echo "============================================"

# ============================================================================
#  函数定义
# ============================================================================

# ----- CPU 压测：mprime -----
CPU_mprime() {
    echo "[CPU] Starting mprime -t 3 ..."
    timeout "$run_time" mprime -t 3 >> "${log_path}/mprime-${times}.log" 2>&1 &
    CPU_PID=$!
    echo "[CPU] mprime PID: $CPU_PID"
}

# ----- 内存压测：stressapptest -----
MEM_stressapptest() {
    # 固定 70% 内存
    local percent=70
    local MemTotalMB=$(free -m | grep Mem | awk '{print $2}')
    local Mem_test=$(echo "scale=0; $MemTotalMB * $percent / 100" | bc)

    echo "[MEM] Starting stressapptest -M ${Mem_test}MB -s ${run_time} ..."
    stressapptest -M "$Mem_test" -s "$run_time" >> "${log_path}/stressapptest-${times}.log" 2>&1 &
    MEM_PID=$!
    echo "[MEM] stressapptest PID: $MEM_PID"
}

# ----- 磁盘压测：fio -----
DISK_fio() {
    echo "[DISK] Starting FIO 4K random R/W test ..."
    cd "${file_dir}"
    ./fiotest.sh "$run_time" >> "${log_path}/fio-${times}.log" 2>&1 &
    DISK_PID=$!
    echo "[DISK] FIO PID: $DISK_PID"
}

# ----- 网卡压测：iperf3 -----
NET_iperf3() {
    if [[ -z "$iperf_pairs" ]]; then
        echo "[NET] No iperf port pairs specified, skip network test"
        return
    fi
    echo "[NET] Starting iperf3 test: $iperf_pairs ..."
    cd "${file_dir}"
    ./iperftest.sh "$iperf_pairs" "$run_time" >> "${log_path}/iperf3-${times}.log" 2>&1 &
    NET_PID=$!
    echo "[NET] iperf3 PID: $NET_PID"
}

# ----- IPMI 日志循环采集 -----
ipmi_print_stress() {
    if ! command -v ipmitool &> /dev/null; then
        echo "[IPMI] ipmitool not installed, skip IPMI monitoring"
        return
    fi
    echo "[IPMI] Starting SEL/SDR/FRU monitoring ..."
    local i=0
    local j=1
    local start_time=$(date "+%Y-%m-%d_%H:%M:%S")
    local start_seconds=$(date -d "$start_time" +%s)

    while (( i <= run_time )); do
        echo "######################### $(date '+%Y-%m-%d_%H:%M:%S') cycle $j #########################" >> "${log_path}/sel.log"
        ipmitool sel elist &>> "${log_path}/sel.log" || echo "cycle $j SEL FAIL" >> "${log_path}/selerr.log"

        echo "######################### $(date '+%Y-%m-%d_%H:%M:%S') cycle $j #########################" >> "${log_path}/sdr.log"
        ipmitool sdr elist &>> "${log_path}/sdr.log" || echo "cycle $j SDR FAIL" >> "${log_path}/sdrerr.log"

        echo "######################### $(date '+%Y-%m-%d_%H:%M:%S') cycle $j #########################" >> "${log_path}/fru.log"
        ipmitool fru &>> "${log_path}/fru.log" || echo "cycle $j FRU FAIL" >> "${log_path}/fruerr.log"

        local end_time=$(date "+%Y-%m-%d_%H:%M:%S")
        local end_seconds=$(date -d "$end_time" +%s)
        i=$((end_seconds - start_seconds))
        ((j++))
    done
    echo "[IPMI] Monitoring done"
}

# ----- SDR 数据 CSV 采集 -----
sdr_stress() {
    if ! command -v ipmitool &> /dev/null; then
        echo "[SDR] ipmitool not installed, skip SDR CSV collection"
        return
    fi
    echo "[SDR] Starting SDR CSV collection ..."
    ipmitool sdr > "${log_path}/sdrtmp.log" 2>/dev/null || true
    sdr_name=$(cat "${log_path}/sdrtmp.log" 2>/dev/null | awk '{print $1"("$4")"}')
    echo "${sdr_name[@]}" | sed 's/[[:space:]]/\,/g' >> "${log_path}/sdr-${times}.csv"

    local i=0
    local start_time=$(date "+%Y-%m-%d_%H:%M:%S")
    local start_seconds=$(date -d "$start_time" +%s)

    while (( i <= run_time )); do
        ipmitool sdr > "${log_path}/sdrtmp.log" 2>/dev/null || true
        sdr_value=$(cat "${log_path}/sdrtmp.log" 2>/dev/null | awk '{print $3}')
        echo "${sdr_value[@]}" | sed 's/[[:space:]]/\,/g' >> "${log_path}/sdr-${times}.csv"

        local end_time=$(date "+%Y-%m-%d_%H:%M:%S")
        local end_seconds=$(date -d "$end_time" +%s)
        i=$((end_seconds - start_seconds))
    done
    rm -f "${log_path}/sdrtmp.log"
    echo "[SDR] CSV collection done"
}

# ----- 系统状态监控 -----
sys_status() {
    echo "[SYS] Starting CPU/MEM/DISK monitoring ..."
    local intervals=$((run_time / 10))
    [[ $intervals -lt 1 ]] && intervals=1

    sar -u 10 "$intervals" >> "${log_path}/cpustat-${times}.log" 2>&1 &
    sar -r 10 "$intervals" >> "${log_path}/memstat-${times}.log" 2>&1 &
    iostat -d -p -xm -t 10 "$intervals" >> "${log_path}/iostat-${times}.log" 2>&1 &
    echo "[SYS] Monitoring started"
}

# ----- 倒计时 -----
ctimer() {
    local test_time=$1
    local i=$1
    local start_time=$(date "+%Y-%m-%d_%H:%M:%S")
    local start_seconds=$(date -d "$start_time" +%s)

    while (( i > 0 )); do
        local end_time=$(date "+%Y-%m-%d_%H:%M:%S")
        local end_seconds=$(date -d "$end_time" +%s)
        i=$((test_time - end_seconds + start_seconds))

        if [[ $i -ge 3600 ]]; then
            ((Hour=i/3600))
            ((j=i%3600))
            ((Minute=j/60))
            ((Second=j%60))
            echo "The test will be finished in: $Hour:$Minute:$Second"
        elif [[ $i -gt 0 ]]; then
            ((Minute=i/60))
            ((Second=i%60))
            echo "The test will be finished in: 0:$Minute:$Second"
        fi
        sleep 1
        clear
    done
    echo "The test is finished!"
}

# ============================================================================
#  测试前：日志采集 & 环境清理
# ============================================================================
echo ""
echo "===== Phase 1: Pre-test Collection ====="

# 采集系统信息基线
cd "${file_dir}"
./sysinfo.sh > "${log_path}/old_info.log" 2>&1
lspci -vvvv > "${log_path}/old_pci.log" 2>&1
if [[ -f /var/log/syslog ]]; then
    cat /var/log/syslog > "${log_path}/old_syslog.log" 2>&1
elif [[ -f /var/log/messages ]]; then
    cat /var/log/messages > "${log_path}/old_syslog.log" 2>&1
else
    echo "No syslog/messages log found" > "${log_path}/old_syslog.log"
fi
dmesg > "${log_path}/old_dmesg.log" 2>&1

# 清除系统日志
echo "Clearing system logs (syslog/dmesg/SEL) ..."
if [[ -f /var/log/syslog ]]; then
    > /var/log/syslog
elif [[ -f /var/log/messages ]]; then
    > /var/log/messages
fi
dmesg -C 2>/dev/null || true
ipmitool sel clear 2>/dev/null || true

echo "Pre-test collection done."

# ============================================================================
#  测试中：并发启动压测
# ============================================================================
echo ""
echo "===== Phase 2: Stress Test Running ====="

# 启动监控
sys_status
ipmi_print_stress &
sdr_stress &

# 启动各项压测
CPU_mprime
MEM_stressapptest
DISK_fio
NET_iperf3

# 倒计时（多给 60s 余量）
cd "${file_dir}"
ctimer $((run_time + 60))

# ============================================================================
#  测试后：日志采集 & 对比
# ============================================================================
echo ""
echo "===== Phase 3: Post-test Collection ====="

# 采集测试后系统信息
cd "${file_dir}"
./sysinfo.sh > "${log_path}/new_info.log" 2>&1
lspci -vvvv > "${log_path}/new_pci.log" 2>&1
if [[ -f /var/log/syslog ]]; then
    cat /var/log/syslog > "${log_path}/new_syslog.log" 2>&1
elif [[ -f /var/log/messages ]]; then
    cat /var/log/messages > "${log_path}/new_syslog.log" 2>&1
else
    echo "No syslog/messages log found" > "${log_path}/new_syslog.log"
fi
dmesg > "${log_path}/new_dmesg.log" 2>&1

# ===== 对比 =====
echo ""
echo "===== Phase 4: Log Comparison ====="

# 系统信息 diff
diff "${log_path}/old_info.log" "${log_path}/new_info.log" > "${log_path}/diff_info.log" 2>&1 || true
# PCIe diff
diff "${log_path}/old_pci.log" "${log_path}/new_pci.log" > "${log_path}/diff_pci.log" 2>&1 || true
# dmesg 错误检查
grep -iE "error|fail|critical|warning|hardware|MCE|panic|oops|bug" "${log_path}/new_dmesg.log" \
    > "${log_path}/dmesg_error.log" 2>&1 || echo "No dmesg error found" > "${log_path}/dmesg_error.log"
# syslog 错误检查
grep -iE "error|fail|critical|warning|hardware|MCE|panic|oops|bug" "${log_path}/new_syslog.log" \
    > "${log_path}/syslog_error.log" 2>&1 || echo "No syslog error found" > "${log_path}/syslog_error.log"
# SEL 错误检查
if [[ -f "${log_path}/sel.log" ]]; then
    grep -iE "critical|non-recoverable|assert|deassert|watchdog|power" "${log_path}/sel.log" \
        > "${log_path}/sel_error.log" 2>&1 || echo "No SEL error found" > "${log_path}/sel_error.log"
fi

# ===== 磁盘 SMART 对比 =====
echo ""
echo "Checking disk SMART status ..."
if [[ -f "${file_dir}/disklist.txt" ]]; then
    for dev in $(cat "${file_dir}/disklist.txt"); do
        smartctl -a "/dev/$dev" > "${log_path}/smart_${dev}_after.log" 2>&1 || true
    done
fi

# 移动 fio 日志
if [[ -d "${file_dir}/fio-log" ]]; then
    mv "${file_dir}/fio-log" "${log_path}/" 2>/dev/null || true
fi

# 移动 iperf 日志
if [[ -d "${file_dir}/iperflog" ]]; then
    mv "${file_dir}/iperflog" "${log_path}/" 2>/dev/null || true
fi

# ============================================================================
#  生成最终报告
# ============================================================================
ReportFile="${log_path}/Result-${times}.log"

{
    echo "=========================================="
    echo "  Debian Stress Test Report"
    echo "  EUT:       $EUTNO"
    echo "  Start:     $times"
    echo "  End:       $(date '+%Y-%m-%d_%H:%M:%S')"
    echo "  Duration:  ${run_time}s"
    echo "=========================================="
    echo ""

    # --- CPU ---
    echo "=== CPU (mprime) ==="
    if [[ -f "${log_path}/mprime-${times}.log" ]]; then
        tail -20 "${log_path}/mprime-${times}.log"
    else
        echo "No mprime log found"
    fi
    echo ""

    # --- MEM ---
    echo "=== Memory (stressapptest) ==="
    if [[ -f "${log_path}/stressapptest-${times}.log" ]]; then
        tail -20 "${log_path}/stressapptest-${times}.log"
    else
        echo "No stressapptest log found"
    fi
    echo ""

    # --- DISK ---
    echo "=== Disk (FIO) ==="
    if [[ -d "${log_path}/fio-log" ]]; then
        for fiofile in "${log_path}/fio-log"/4k*.log; do
            if [[ -f "$fiofile" ]]; then
                echo "--- $(basename "$fiofile") ---"
                grep -E "READ:|WRITE:|read:|write:|bw=" "$fiofile" | tail -5
                echo ""
            fi
        done
    else
        echo "No FIO log found"
    fi
    echo ""

    # --- NET ---
    echo "=== Network (iperf3) ==="
    if [[ -d "${log_path}/iperflog" ]]; then
        for iperffile in "${log_path}/iperflog"/*/*.log; do
            if [[ -f "$iperffile" ]]; then
                echo "--- $(basename "$iperffile") ---"
                grep -E "sender|receiver" "$iperffile" | tail -5
                echo ""
            fi
        done
    else
        echo "No iperf3 log or not configured"
    fi
    echo ""

    # --- Error Summary ---
    echo "=== Error Summary ==="
    echo ""
    echo "--- dmesg errors ---"
    cat "${log_path}/dmesg_error.log" 2>/dev/null | head -50
    echo ""
    echo "--- syslog errors ---"
    cat "${log_path}/syslog_error.log" 2>/dev/null | head -50
    echo ""
    echo "--- SEL errors ---"
    cat "${log_path}/sel_error.log" 2>/dev/null | head -50
    echo ""
    echo "--- PCIe diff ---"
    cat "${log_path}/diff_pci.log" 2>/dev/null | head -30
    echo ""
    echo "--- Sysinfo diff ---"
    cat "${log_path}/diff_info.log" 2>/dev/null | head -30
    echo ""

    echo "=========================================="
    echo "  Test Complete"
    echo "=========================================="

} > "$ReportFile"

echo ""
echo "=========================================="
echo "  ALL TEST COMPLETE!"
echo "  Report: $ReportFile"
echo "  Logs:   $log_path"
echo "=========================================="
