#!/bin/bash
# Debian iperf3 网卡回环压力测试脚本
# 用途：使用 network namespace 隔离，本机双网卡 iperf3 回环测试
# 用法：./iperftest.sh <port_pairs> <run_time>
# 示例：./iperftest.sh ens1f0-ens1f1,ens2f0-ens2f1 3600

if [[ -z "$1" ]]; then
    echo "Usage:"
    echo "    $0 <port_pairs> [run_time]"
    echo "    port_pairs: 网口对列表, 用逗号分隔, 每对用 - 连接"
    echo "    run_time:   测试时长(秒), 默认 60"
    echo ""
    echo "Example:"
    echo "    $0 ens1f0-ens1f1,ens2f0-ens2f1 3600"
    exit 1
fi

file_dir=$(cd "$(dirname "$0")" && pwd)
if [[ ! -d "${file_dir}/iperflog" ]]; then
    mkdir "${file_dir}/iperflog"
fi
LogDir="${file_dir}/iperflog/log-$(date '+%Y%m%d%H%M%S')"
mkdir -p "$LogDir"

TestTime=${2:-60}

echo "===== iperf3 Network Stress Test ====="
echo "Port pairs: $1"
echo "Test time:  ${TestTime}s"
echo "Log dir:     $LogDir"

# ===== 检查网口链路状态 =====
check_link() {
    local iface=$1
    local ns=$2

    if [[ -z "$ns" ]]; then
        if ! ip addr show "$iface" 2>/dev/null | grep -q 'state UP'; then
            echo "  $iface not link up, try up ..."
            ip link set "$iface" up 2>/dev/null
            return 1
        fi
    else
        if ! ip netns exec "$ns" ip addr show "$iface" 2>/dev/null | grep -q 'state UP'; then
            echo "  $iface not link up in $ns, try up ..."
            ip netns exec "$ns" ip link set "$iface" up 2>/dev/null
            return 1
        fi
    fi
    return 0
}

# ===== 清理残留 namespace =====
cleanup_ns() {
    for ns in nstest1 nstest2; do
        if ip netns list 2>/dev/null | grep -q "$ns"; then
            # 把网口移回默认 namespace
            for iface in $(ip netns pids "$ns" 2>/dev/null; ip netns exec "$ns" ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | grep -v lo); do
                ip netns exec "$ns" ip link set "$iface" netns 1 2>/dev/null
            done
            ip netns del "$ns" 2>/dev/null
            echo "Cleaned up residual namespace: $ns"
        fi
    done
}
cleanup_ns

# ===== 创建 network namespace =====
if ip netns list | grep -q nstest1; then
    echo "Warning: nstest1 already exists. Please check if another test is running."
    echo "         If not, manually run: ip netns del nstest1"
    exit 1
else
    ip netns add nstest1
fi

if ip netns list | grep -q nstest2; then
    echo "Warning: nstest2 already exists. Please check if another test is running."
    echo "         If not, manually run: ip netns del nstest2"
    exit 1
else
    ip netns add nstest2
fi

# ===== 开始测试 =====
num=1
echo ""
echo "Starting iperf3 test ..."

for testport in $(echo "$1" | tr -s ',' ' '); do
    echo ""
    echo "Checking $testport ..."

    eth1=$(echo "$testport" | cut -d'-' -f1)
    eth2=$(echo "$testport" | cut -d'-' -f2)

    # 检查网口是否存在
    if [[ ! -e "/sys/class/net/$eth1" ]]; then
        echo "Error: $eth1 does not exist, skip"
        continue
    fi
    if [[ ! -e "/sys/class/net/$eth2" ]]; then
        echo "Error: $eth2 does not exist, skip"
        continue
    fi

    # 移入 namespace 并启动
    ip link set "$eth1" netns nstest1
    ip link set "$eth2" netns nstest2
    ip netns exec nstest1 ip link set "$eth1" up
    ip netns exec nstest2 ip link set "$eth2" up

    echo "  Waiting for link negotiation (10s) ..."
    sleep 10

    # 检查链路
    check_link "$eth1" nstest1
    if [[ $? -ne 0 ]]; then
        echo "Error: $eth1 not link up, check cable, skip"
        ip netns exec nstest1 ip link set "$eth1" netns 1
        ip netns exec nstest2 ip link set "$eth2" netns 1
        continue
    fi
    check_link "$eth2" nstest2
    if [[ $? -ne 0 ]]; then
        echo "Error: $eth2 not link up, check cable, skip"
        ip netns exec nstest1 ip link set "$eth1" netns 1
        ip netns exec nstest2 ip link set "$eth2" netns 1
        continue
    fi

    # 配置 IP
    ip netns exec nstest1 ip addr add "10.10.${num}.1/24" dev "$eth1"
    ip netns exec nstest2 ip addr add "10.10.${num}.2/24" dev "$eth2"

    # Ping 测试
    if ! ip netns exec nstest1 ping "10.10.${num}.2" -c 3 -W 5 &> /dev/null; then
        echo "Error: ping 10.10.${num}.2 fail, check cable, skip"
        ip netns exec nstest1 ip link set "$eth1" netns 1
        ip netns exec nstest2 ip link set "$eth2" netns 1
        continue
    fi
    echo "  Ping 10.10.${num}.2 OK"

    # 启动 iperf3 测试
    echo "  Starting iperf3: $eth1 <-> $eth2 ..."
    ip netns exec nstest1 iperf3 -s -p $((5200+num)) -D
    sleep 3
    ip netns exec nstest2 iperf3 -c "10.10.${num}.1" -P 4 -p $((5200+num)) -t "$TestTime" -i 30 \
        >> "${LogDir}/${testport}.log" 2>&1 &

    ((num++))
done

# ===== 等待测试完成 =====
echo ""
echo "Waiting for iperf3 tests to finish ..."
while true; do
    if pgrep -f "iperf3 -c 10.10" &> /dev/null; then
        sleep 5
    else
        # 停掉 server
        pkill -f "iperf3 -s" 2>/dev/null
        break
    fi
done

# ===== 清理 namespace =====
# 先把网口移回默认 namespace
for ns in nstest1 nstest2; do
    if ip netns list | grep -q "$ns"; then
        ifaces=$(ip netns exec "$ns" ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | grep -v lo)
        for iface in $ifaces; do
            ip netns exec "$ns" ip link set "$iface" netns 1 2>/dev/null
        done
        ip netns del "$ns"
    fi
done

echo ""
echo "===== iperf3 Test Done ====="
echo "Logs saved in: $LogDir"
