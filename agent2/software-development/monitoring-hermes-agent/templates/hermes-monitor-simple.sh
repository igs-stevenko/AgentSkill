#!/bin/bash
# 簡化版監控 - 只顯示重要訊息

PROFILE=${1:-agent2}
LOG_PATH="/home/stevenko/.hermes/profiles/$PROFILE/logs/agent.log"

echo "🤖 監控 $PROFILE - 只顯示重要動作"
echo "按 Ctrl+C 停止"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

tail -f "$LOG_PATH" | grep --line-buffered -E "msg=|API call|tool.*completed|Turn ended|ERROR|WARNING" | while read -r line; do
    TIME=$(echo "$line" | grep -oP '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}')
    
    if echo "$line" | grep -q "msg="; then
        MSG=$(echo "$line" | sed -n "s/.*msg='\([^']*\)'.*/\1/p")
        echo "💬 [$TIME] 使用者: $MSG"
    elif echo "$line" | grep -q "API call"; then
        echo "📡 [$TIME] API 呼叫中..."
    elif echo "$line" | grep -q "tool.*completed"; then
        TOOL=$(echo "$line" | grep -oP 'tool \w+')
        DURATION=$(echo "$line" | grep -oP '\d+\.\d+s')
        echo "🔧 [$TIME] $TOOL 完成 ($DURATION)"
    elif echo "$line" | grep -q "Turn ended"; then
        echo "✅ [$TIME] 回合結束"
        echo ""
    elif echo "$line" | grep -q "ERROR"; then
        echo "❌ [$TIME] 錯誤: $line"
    fi
done
