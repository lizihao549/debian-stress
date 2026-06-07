#!/bin/bash
# Debian 系统信息采集脚本
# 用途：采集服务器完整硬件/软件配置信息
# 用法：./sysinfo.sh

sysinfo() {
    echo "=========================================="
    echo "       System Information Collection"
    echo "       Date: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "=========================================="

    # ===== 主板/BIOS/BMC =====
    board_vendor=$(cat /sys/class/dmi/id/board_vendor 2>/dev/null || echo "N/A")
    board_name=$(cat /sys/class/dmi/id/board_name 2>/dev/null || echo "N/A")
    bios_version=$(cat /sys/class/dmi/id/bios_version 2>/dev/null || echo "N/A")
    bmc_version=$(ipmitool mc info 2>/dev/null | grep -i "firmware revision" | awk '{print $4}')
    [[ -z "$bmc_version" ]] && bmc_version="N/A"

    echo ""
    echo "=== Board & Firmware ==="
    echo "Vendor:     $board_vendor"
    echo "Board:      $board_name"
    echo "BIOS:       $bios_version"
    echo "BMC:        $bmc_version"

    # ===== OS =====
    echo ""
    echo "=== Operating System ==="
    if [[ -f /etc/debian_version ]]; then
        os="Debian $(cat /etc/debian_version)"
    elif [[ -f /etc/os-release ]]; then
        os=$(grep -i PRETTY_NAME /etc/os-release | cut -d'=' -f2 | tr -d '"')
    else
        os="Unknown"
    fi
    kernel_version=$(uname -r)
    echo "OS:         $os"
    echo "Kernel:     $kernel_version"
    echo "Hostname:   $(hostname)"
    echo "Uptime:     $(uptime -p)"

    # ===== CPU =====
    echo ""
    echo "=== CPU ==="
    lshw -class processor 2>/dev/null | grep "*-cpu" -A 11
    echo ""
    echo "CPU Threads: $(nproc)"
    echo "CPU Sockets: $(lscpu | grep "Socket(s):" | awk '{print $2}')"
    echo "Cores/Socket: $(lscpu | grep "Core(s) per socket:" | awk '{print $4}')"

    # ===== PSU =====
    echo ""
    echo "=== PSU Information ==="
    lshw -c power 2>/dev/null || echo "No PSU info available"

    # ===== Memory (DIMM 级别) =====
    echo ""
    echo "=== Memory ==="
    mem_total=0
    mem_unit="GB"

    # 获取内存单位
    dmidecode -t memory 2>/dev/null | grep "DMI type 17" -A 25 | grep -i "size" | grep -i "MB" >/dev/null 2>&1
    if [[ $? -eq 0 ]]; then
        mem_unit="MB"
    fi

    mem_locate=$(dmidecode -t memory 2>/dev/null | grep "DMI type 17" -A 9 | grep -i "Locator:" | awk -F ":" '{print $2}')

    OLDIFS="$IFS"
    IFS=$'\n'
    for i in $mem_locate; do
        i=$(echo "$i" | sed 's/^[[:space:]]*//')
        [[ -z "$i" ]] && continue
        num=$(dmidecode -t memory 2>/dev/null | grep -n -w "$i" | cut -d : -f 1 | head -1)
        [[ -z "$num" ]] && continue

        dmidecode -t memory 2>/dev/null | grep -n -i "Type" | grep "^$((num+2)):" | grep -i "unknown" >/dev/null 2>&1
        if [[ $? -eq 0 ]]; then
            echo "$i: N/A"
            continue
        fi

        manufacturer=$(dmidecode -t memory 2>/dev/null | grep -i -n "manufacturer" | grep "^$((num+5)):" | cut -d : -f 3)
        type=$(dmidecode -t memory 2>/dev/null | grep -i -n "type" | grep "^$((num+2)):" | cut -d : -f 3 | awk '{print $1}')
        speed=$(dmidecode -t memory 2>/dev/null | grep -i -n "speed" | grep "^$((num+4)):" | cut -d : -f 3)
        size=$(dmidecode -t memory 2>/dev/null | grep -i -n "size" | grep "^$((num-3)):" | cut -d : -f 3 | awk '{print $1}')
        PN=$(dmidecode -t memory 2>/dev/null | grep -i -n "Part Number" | grep "^$((num+8)):" | cut -d : -f 3 | awk '{print $1}')
        SN=$(dmidecode -t memory 2>/dev/null | grep -i -n "Serial Number" | grep "^$((num+6)):" | cut -d : -f 3 | awk '{print $1}')

        [[ -n "$size" && "$size" != "No" ]] && mem_total=$(echo "scale=0;$mem_total + $size" | bc 2>/dev/null || echo "$mem_total")
        echo "$i: $manufacturer $PN $SN $type $speed ${size} $mem_unit"
    done
    IFS="$OLDIFS"
    echo ""
    echo "Total Memory: ${mem_total} ${mem_unit}"

    # ===== Network =====
    echo ""
    echo "=== Network ==="
    network_devices=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^(ens|eno|enx|enp|eth[0-9])')
    for dev in $network_devices; do
        speed=$(ethtool "$dev" 2>/dev/null | grep "Speed" | awk '{print $2}')
        driver=$(ethtool -i "$dev" 2>/dev/null | grep "^driver:" | awk '{print $2}')
        drv_ver=$(ethtool -i "$dev" 2>/dev/null | grep "^version:" | awk '{print $2}')
        fw_ver=$(ethtool -i "$dev" 2>/dev/null | grep "firmware-version:" | awk -F"firmware-version:" '{print $2}' | xargs)
        link=$(ip -o link show "$dev" | awk '{print $NF}')
        echo "$dev  Driver:$driver $drv_ver  Firmware:$fw_ver  Speed:$speed  State:$link"
    done

    # ===== Disk (SATA/SAS) =====
    echo ""
    echo "=== Disk (SATA/SAS) ==="
    HDDcount=$(lsblk -d -o NAME,TYPE | grep disk | grep "^sd" | awk '{print $1}' | wc -l)
    echo "Disk Count: $HDDcount"
    printf "%-8s%-45s%-30s%-20s\n" "Device" "Model" "Serial Number" "Firmware"
    for dev in $(lsblk -d -o NAME,TYPE | grep disk | grep "^sd" | awk '{print $1}'); do
        Model=$(smartctl -i "/dev/$dev" 2>/dev/null | awk -F ":" '/Device Model/{print $2}' | xargs)
        [[ -z "$Model" ]] && Model=$(smartctl -i "/dev/$dev" 2>/dev/null | awk -F ":" '/Model Family/{print $2}' | xargs)
        SN=$(smartctl -i "/dev/$dev" 2>/dev/null | awk -F ":" '/Serial Number/{print $2}' | xargs)
        FW=$(smartctl -i "/dev/$dev" 2>/dev/null | awk -F ":" '/Firmware Version/{print $2}' | xargs)
        printf "%-8s%-45s%-30s%-20s\n" "$dev" "$Model" "$SN" "$FW"
    done

    # ===== NVMe =====
    echo ""
    echo "=== NVMe ==="
    if command -v nvme &> /dev/null; then
        nvme_count=$(nvme list 2>/dev/null | tail -n +3 | wc -l)
        echo "NVMe Count: $nvme_count"
        nvme list 2>/dev/null || echo "No NVMe devices"
    else
        echo "nvme-cli not installed, skip"
    fi

    # ===== PCIe Devices ====
    echo ""
    echo "=== PCIe Devices ==="
    pcie_addrs=$(lspci 2>/dev/null | grep -i 'Mellanox\|NVIDIA\|LSI\|Broadcom\|Ethernet\|Non-Volatile\|accelerators' | awk '{print $1}')
    pcie_num=$(echo "$pcie_addrs" | grep -c .)
    echo "PCIe Device Count: $pcie_num"
    for addr in $pcie_addrs; do
        pcie_device=$(lspci 2>/dev/null | grep "$addr")
        LnkCap=$(lspci -vvv -s "$addr" 2>/dev/null | grep "LnkCap:")
        LnkSta=$(lspci -vvv -s "$addr" 2>/dev/null | grep "LnkSta:")
        echo "$pcie_device"
        echo "  $LnkCap"
        echo "  $LnkSta"
    done

    echo ""
    echo "=========================================="
    echo "       Information Collection Done"
    echo "=========================================="
}

sysinfo
