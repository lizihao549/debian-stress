#!/bin/bash
# Debian FIO 磁盘压力测试脚本
# 用途：自动识别非 OS 盘，跑 4K 随机读写混合测试
# 用法：./fiotest.sh <run_time>
# 示例：./fiotest.sh 3600

if [[ -z "$1" ]]; then
    echo "Usage: $0 <run_time_seconds>"
    echo "Example: $0 3600"
    exit 1
fi

run_time=$1
file_dir=$(cd "$(dirname "$0")" && pwd)
times=$(date "+%Y-%m-%d_%H:%M:%S")

# 创建日志目录
if [[ ! -d "${file_dir}/fio-log" ]]; then
    mkdir "${file_dir}/fio-log"
fi
log_path="${file_dir}/fio-log"

echo "===== FIO Disk Stress Test ====="
echo "Test time: ${run_time}s"
echo "Log path: ${log_path}"

# ===== 自动识别非 OS 盘 =====
echo ""
echo "[1/3] Identifying non-OS disks ..."

# 列出所有磁盘
lsblk -l -o NAME,TYPE | grep disk | awk '{print $1}' > "${file_dir}/disklist.tmp"

# 识别 OS 盘（挂载 / 或 /boot 的盘）
os_disks=$(lsblk -o NAME,MOUNTPOINT -l | grep -E '/$|/boot' | awk '{print $1}' | sed 's/[0-9]*$//' | sort -u)
echo "$os_disks" > "${file_dir}/os_disk.txt"

# 过滤掉 OS 盘
if [[ -s "${file_dir}/os_disk.txt" ]]; then
    grep -v -w -f "${file_dir}/os_disk.txt" "${file_dir}/disklist.tmp" > "${file_dir}/disklist.txt"
else
    cp "${file_dir}/disklist.tmp" "${file_dir}/disklist.txt"
fi

disk_count=$(wc -l < "${file_dir}/disklist.txt")
echo "OS disks (excluded): $(cat "${file_dir}/os_disk.txt" | tr '\n' ' ')"
echo "Test disks: $(cat "${file_dir}/disklist.txt" | tr '\n' ' ')"
echo "Total test disks: $disk_count"

if [[ $disk_count -eq 0 ]]; then
    echo "Error: No non-OS disk found, abort."
    exit 1
fi

# ===== 清理残留 fio 进程 =====
killfio() {
    local fiopid=$(pgrep fio)
    if [[ -n "$fiopid" ]]; then
        echo "Killing residual fio processes: $fiopid"
        kill -9 $fiopid 2>/dev/null
    fi
}
killfio

# ===== 启动 FIO 压测 =====
echo ""
echo "[2/3] Starting FIO 4K random R/W test on $disk_count disks ..."

for dev in $(cat "${file_dir}/disklist.txt"); do
    echo "  Starting fio on /dev/$dev ..."
    fio -filename="/dev/$dev" \
        -iodepth=32 \
        -rw=randrw \
        -rwmixread=70 \
        -thread \
        -ioengine=libaio \
        -direct=1 \
        -bs=4k \
        -size=100% \
        -numjobs=1 \
        -time_based \
        -runtime="$run_time" \
        -ramp_time=10 \
        -group_reporting \
        -name="$dev" \
        >> "${log_path}/4k${dev}.log" 2>&1 &
done

echo ""
echo "[3/3] FIO started. Waiting for completion ..."
echo "      Monitor logs in: ${log_path}/"
echo "      Use 'tail -f ${log_path}/4k*.log' to watch progress"

# 等待所有 fio 进程结束
wait $(pgrep -f "fio -filename")
echo "===== FIO Test Complete ====="
