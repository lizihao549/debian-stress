#!/bin/bash
# Debian 压力测试环境搭建脚本
# 用途：一键安装所有压测依赖
# 用法：sudo ./setupenv.sh

set -e

echo "===== Debian Stress Test Environment Setup ====="

# 检查是否 root
if [[ $EUID -ne 0 ]]; then
    echo "Error: 请使用 root 权限运行 (sudo ./setupenv.sh)"
    exit 1
fi

echo "[1/4] 更新软件源 ..."
apt update -y

echo "[2/4] 安装基础工具 ..."
apt install -y \
    net-tools \
    ipmitool \
    zip \
    unzip \
    smartmontools \
    pciutils \
    lshw \
    sysstat \
    dos2unix \
    bc \
    ethtool \
    iperf3 \
    fio \
    sshpass \
    nvme-cli \
    dmidecode

echo "[3/4] 安装压测工具 ..."

# stressapptest
if ! command -v stressapptest &> /dev/null; then
    echo "  安装 stressapptest ..."
    if apt list --installed 2>/dev/null | grep -q stressapptest; then
        echo "  stressapptest 已安装"
    else
        # Debian 12+ 有包，旧版需要编译
        if apt-cache search stressapptest | grep -q stressapptest; then
            apt install -y stressapptest
        else
            echo "  stressapptest 未找到 apt 包，尝试编译安装 ..."
            apt install -y build-essential gcc g++ make
            cd /tmp
            if [[ ! -d stressapptest ]]; then
                git clone https://github.com/stressapptest/stressapptest.git
            fi
            cd stressapptest
            ./configure --disable-default-prefix
            make -j$(nproc)
            make install
            cd -
            echo "  stressapptest 编译安装完成"
        fi
    fi
else
    echo "  stressapptest 已安装"
fi

# mprime
if ! command -v mprime &> /dev/null; then
    echo "  安装 mprime ..."
    ARCH=$(uname -m)
    cd /tmp
    if [[ "$ARCH" == "x86_64" ]]; then
        MPRIME_URL="https://www.mersenne.org/ftp_root/gimps/p95v312a6.linux64.tar.gz"
    elif [[ "$ARCH" == "aarch64" ]]; then
        MPRIME_URL="https://www.mersenne.org/ftp_root/gimps/p95v312a6.arm64.tar.gz"
    else
        echo "  不支持的架构: $ARCH，请手动下载 mprime"
        MPRIME_URL=""
    fi

    if [[ -n "$MPRIME_URL" ]]; then
        wget -q "$MPRIME_URL" -O mprime.tar.gz
        mkdir -p /opt/mprime
        tar -xzf mprime.tar.gz -C /opt/mprime
        ln -sf /opt/mprime/mprime /usr/local/bin/mprime
        rm -f mprime.tar.gz
        echo "  mprime 安装完成 -> /opt/mprime/mprime"
    fi
else
    echo "  mprime 已安装"
fi

echo "[4/4] 验证安装 ..."
TOOLS="ipmitool fio iperf3 stressapptest mprime smartctl lshw lspci sar iostat ethtool nvme"
ALL_OK=true
for tool in $TOOLS; do
    if command -v $tool &> /dev/null; then
        echo "  [OK] $tool"
    else
        echo "  [MISS] $tool"
        ALL_OK=false
    fi
done

echo ""
if $ALL_OK; then
    echo "===== 所有工具安装完成 ====="
else
    echo "===== 部分工具未安装成功，请手动检查 ====="
fi
