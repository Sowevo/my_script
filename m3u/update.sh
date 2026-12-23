#!/bin/sh
# 从 wuwentao/bj-unicom-iptv 生成家庭局域网的 msd_lite 播放列表：
# 1) 保留全部频道（含购物台等）与完整台标、分组、tvg-name
# 2) 同名多画质仅保留最高清晰度（4K HDR > 4K SDR > 1080p > 1080i > 高清 > 标清），列表更清爽且与路由器预热 1:1 对齐
set -eu
cd "$(dirname "$0")"

url="https://raw.githubusercontent.com/wuwentao/bj-unicom-iptv/master/bj-unicom-iptv.m3u"
proxy="${PROXY_BASE:-http://10.0.0.1:23234/rtp/}"

# 使用临时目录 + trap 清理，保证中途下载或解析失败时不破坏现有 IPTV_Unicom.m3u
tmp=$(mktemp -d ./iptv.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL --retry 2 --max-time 30 "$url" -o "$tmp/source.m3u"

python3 - "$tmp/source.m3u" "$proxy" "$tmp/list.m3u" <<'PY'
import re
import sys

src_path, proxy, out_path = sys.argv[1:4]

ATTR_RE = re.compile(r'([a-zA-Z0-9_-]+)="([^"]*)"')
MCAST_RE = re.compile(r'^(?:rtp|udp)://(239\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+)$')

# 本身就以「4K / 超清」命名的独立频道，清洗画质后缀时必须保留原名
KEEP_STANDALONE = {"CCTV-4K", "CCTV 4K", "爱上4K", "求索记录4K", "求索纪录4K", "北京IPTV", "4K超清"}

# 修正部分频道在 APTV 默认 EPG（epg.aptv.app）中无法命中的 tvg-name
TVG_NAME_FIXUPS = {
    "BRTV文艺": "北京文艺",
    "BRTV纪实科教": "北京纪实科教",
    "BRTV影视": "北京影视",
    "BRTV财经": "北京财经",
    "BRTV体育休闲": "北京体育休闲",
    "BRTV生活": "北京生活",
    "BRTV新闻": "北京新闻",
    "中国教育1台": "中国教育1台",
    "求索纪录4K": "求索记录",
    "CGTN 记录": "CGTN纪录",
    "CGTN 西班牙语": "CGTN西班牙语",
    "CGTN 法语": "CGTN法语",
    "CGTN 阿拉伯语": "CGTN阿拉伯语",
    "CGTN 俄语": "CGTN俄语",
    "IPTV收视指南": "收视指南",
    "IPTV热播剧场": "热播剧场",
    "IPTV经典电影": "经典电影",
    "IPTV魅力时尚": "魅力时尚",
    "IPTV少儿动画": "少儿动画",
    "IPTV城市剧场": "城市剧场",
    "IPTV军旅剧场": "军旅剧场",
    "IPTV古装剧场": "古装剧场",
    "IPTV音乐现场": "音乐现场",
    "IPTV地理": "地理",
    "IPTV美妆": "美妆",
    "IPTV精选": "精选",
    "IPTV解密": "解密",
    "IPTV军事": "军事",
    "IPTV戏曲": "戏曲",
    "IPTV早教": "早教",
    "IPTV动画": "动画",
    "IPTV好学生": "好学生",
    "IPTV鉴赏": "鉴赏",
    "IPTV墨宝": "墨宝",
    "IPTV光影": "光影",
    "IPTV爱生活": "爱生活",
    "IPTV武术": "武术",
    "IPTV高网": "高尔夫网球",
    "IPTV足球": "足球",
    "IPTV武侠剧场": "武侠剧场",
    "IPTV喜剧影院": "喜剧影院",
    "IPTV动作影院": "动作影院",
    "IPTV家庭影院": "家庭影院",
    "IPTV星影": "星影",
}


def parse_m3u(path):
    header = "#EXTM3U"
    items = []
    pending_inf = None
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            line = raw.strip()
            if not line:
                continue
            if line.startswith("#EXTM3U"):
                header = line
                continue
            if line.startswith("#EXTINF:"):
                pending_inf = line
                continue
            if line.startswith("#"):
                continue
            m = MCAST_RE.match(line)
            if pending_inf and m:
                attrs = dict(ATTR_RE.findall(pending_inf))
                raw_name = pending_inf.split(",")[-1].strip()
                items.append({
                    "addr": m.group(1),
                    "raw_name": raw_name,
                    "attrs": attrs,
                })
            pending_inf = None
    return header, items


def quality_rank(raw_name: str) -> int:
    """为同一频道的不同清晰度打分，确保 APTV 合并后默认优先使用最高画质源。"""
    u = raw_name.upper()
    if "4K" in u and "HDR" in u:
        return 6
    if "超高清HDR" in u or "超清HDR" in u:
        return 6
    if "4K" in u or "超高清" in u or "超清" in u:
        return 5
    if "1080P" in u:
        return 4
    if "1080I" in u:
        return 3
    if "高清" in raw_name:
        return 2
    return 1


def normalize_name(raw_name: str) -> str:
    """统一同一频道在不同清晰度下的显示名，让 APTV 自动合并成单行多源频道。"""
    # 去掉方括号标签，如 [1]、[高清]、[1080p]、[4K HDR]
    s = re.sub(r"\[[^\]]*\]", "", raw_name).strip()
    # 统一 CCTV16 -> CCTV-16，避免「CCTV16奥林匹克」和「CCTV-16奥林匹克」无法合并
    s = re.sub(r"^CCTV(\d+)", r"CCTV-\1", s)
    if s in KEEP_STANDALONE:
        return s
    # 先剥离“超高清/高清/标清/源N”，再检查独立 4K 频道名（避免把 CCTV-4K超高清 误洗成 CCTV）
    s = re.sub(r"(?:超高清|高清|标清|源\d+)$", "", s).strip()
    if s in KEEP_STANDALONE:
        return s
    # 剥离剩余末尾的 4K/超清后缀（如 4K HDR、4K SDR、4K源1）
    while True:
        ns = re.sub(r"(?:4K\s*HDR|4K\s*SDR|4K源\d*|4K|超清|源\d+)$", "", s, flags=re.IGNORECASE).strip()
        if ns == s or not ns or ns in KEEP_STANDALONE:
            break
        s = ns
    return s


def clean_group(group: str) -> str:
    """统一分组名：去掉 [高清]/[标清]/[4K] 前缀并取主分组，避免同一台因不同画质被拆到不同分组。"""
    if not group:
        return "其他"
    first = group.split(";")[0].strip()
    cleaned = re.sub(r"^\[[^\]]+\]", "", first).strip()
    return cleaned or first


header, items = parse_m3u(src_path)

# 按组播地址去重，保留原始顺序
seen_addr = set()
ordered_streams = []
for it in items:
    addr = it["addr"]
    if addr in seen_addr:
        continue
    seen_addr.add(addr)
    it["norm_name"] = normalize_name(it["raw_name"])
    it["rank"] = quality_rank(it["raw_name"])
    ordered_streams.append(it)

# 按统一后的频道名聚合，保持首次出现的频道顺序
groups_by_name = {}
channel_order = []
for it in ordered_streams:
    name = it["norm_name"]
    if name not in groups_by_name:
        groups_by_name[name] = []
        channel_order.append(name)
    groups_by_name[name].append(it)

out_lines = [header]
total_streams = 0
multi_channels = []

for name in channel_order:
    streams = groups_by_name[name]
    # 同一频道的不同清晰度共享最完整的一份元数据
    best_tvg_name = ""
    best_logo = ""
    best_group = ""
    for st in streams:
        a = st["attrs"]
        if not best_tvg_name and a.get("tvg-name"):
            best_tvg_name = a["tvg-name"]
        if not best_logo and a.get("tvg-logo"):
            best_logo = a["tvg-logo"]
        if not best_group and a.get("group-title"):
            best_group = clean_group(a["group-title"])
    if not best_group:
        best_group = "其他"
    if name in TVG_NAME_FIXUPS:
        best_tvg_name = TVG_NAME_FIXUPS[name]

    # 画质从高到低排序，仅保留最高清晰度那 1 路
    streams_sorted = sorted(streams, key=lambda x: -x["rank"])
    if len(streams_sorted) > 1:
        multi_channels.append((name, [s["raw_name"] for s in streams_sorted]))

    st = streams_sorted[0]
    parts = ["#EXTINF:-1"]
    if best_tvg_name:
        parts.append(f'tvg-name="{best_tvg_name}"')
    if best_logo:
        parts.append(f'tvg-logo="{best_logo}"')
    parts.append(f'group-title="{best_group}"')
    out_lines.append(" ".join(parts) + f",{name}")
    out_lines.append(f"{proxy}{st['addr']}")
    total_streams += 1

if total_streams == 0:
    raise SystemExit("parsed 0 multicast streams")

with open(out_path, "w", encoding="utf-8", newline="\n") as f:
    f.write("\n".join(out_lines) + "\n")

print(f"Total streams: {total_streams}, merged unique channels: {len(channel_order)}, multi-source channels: {len(multi_channels)}")
PY

# 原子替换输出文件
mv "$tmp/list.m3u" IPTV_Unicom.m3u
echo "已更新 IPTV_Unicom.m3u，共 $(grep -c '^#EXTINF:' IPTV_Unicom.m3u) 条流"
