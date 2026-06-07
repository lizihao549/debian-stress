#!/bin/bash
# 倒计时工具
# 用法：./ctimer.sh <seconds>
# 示例：./ctimer.sh 3600

if [[ -z "$1" ]]; then
    echo "Usage: $0 <seconds>"
    exit 1
fi

i=$1
start_time=$(date "+%Y-%m-%d_%H:%M:%S")
start_seconds=$(date -d "$start_time" +%s)

while (( i >= 0 )); do
    if [[ $i -eq 0 ]]; then
        echo "The test is finished!"
        exit
    fi

    if [[ $i -ge 3600 ]]; then
        ((Hour=i/3600))
        ((j=i%3600))
        ((Minute=j/60))
        ((Second=j%60))
        echo "The test will be finished in: $Hour:$Minute:$Second"
    else
        ((Minute=i/60))
        ((Second=i%60))
        echo "The test will be finished in: 0:$Minute:$Second"
    fi

    sleep 1
    clear

    end_time=$(date "+%Y-%m-%d_%H:%M:%S")
    end_seconds=$(date -d "$end_time" +%s)
    i=$(( $1 - (end_seconds - start_seconds) ))
done
