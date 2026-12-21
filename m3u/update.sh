#!/bin/sh
# 从北京联通组播源生成家庭局域网的 msd_lite 播放列表。
set -eu
cd "$(dirname "$0")"

url=https://raw.githubusercontent.com/qwerttvv/Beijing-IPTV/master/IPTV-Unicom-Multicast.m3u
proxy=http://10.0.0.1:23234/rtp/
tmp=$(mktemp -d ./iptv.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 2 --max-time 30 "$url" -o "$tmp/source"

# 保留 EPG 和频道信息，跳过注释掉的备用频道。校验通过后再替换旧文件。
awk -v proxy="$proxy" '
    { sub(/\r$/, "") }
    NR == 1 { if ($0 !~ /^#EXTM3U/) exit 1; print; next }
    /^#EXTINF:/ { if (pending) exit 1; pending = 1; print; next }
    /^#/ || /^[[:space:]]*$/ { next }
    {
        if (!pending || $0 !~ /^rtp:\/\/239[.]3[.]1[.][0-9]+:[0-9]+$/) exit 1
        sub(/^rtp:\/\//, proxy)
        print
        pending = 0
        count++
    }
    END { if (!count || pending) exit 1 }
' "$tmp/source" > "$tmp/list" || {
    echo "组播列表格式异常，已保留旧文件" >&2
    exit 1
}
mv "$tmp/list" IPTV_Unicom.m3u
echo "已更新 IPTV_Unicom.m3u，共 $(grep -c '^#EXTINF:' IPTV_Unicom.m3u) 个频道"
