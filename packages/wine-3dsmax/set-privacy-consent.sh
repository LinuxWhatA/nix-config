#!/usr/bin/env bash
# 记录 Autodesk 桌面隐私偏好（已登录用户），避免「Privacy Settings」对话框每次弹：wine 下提交该
# 对话框会让 3ds Max 以 244 退出且答案从不落盘（UserConsent/<userId>.json 保持 optIn=null、
# userActionRequired=true），于是下次还会再问。
#
# 顺带关掉欢迎页/启动扩展屏：AppData 下每语言子目录的 3dsMax.ini 里 [WelcomeScreen] ShowAtStartupExt。
# 该文件是 UTF-16 LE（带 BOM）+ CRLF，3ds Max 用 Windows INI API 读它，编码/换行一旦写坏整份 INI
# 就会被当乱码丢弃，因此这里用 Python 保持原编码与 BOM 回写，只动目标这一行。
#
# 用法：set-privacy-consent.sh [improve=0|1] [offers=0|1]（默认全关，即所有复选框都不勾）
set -euo pipefail
here=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
source "$here/env.sh"
source "$here/procscan.sh"

improve=${1:-0}; offers=${2:-0}

# prefix 缺失时 wine 会顺手建一个空 prefix，这里宁可响亮失败。
[ -f "$WINEPREFIX/system.reg" ] || {
  echo "prefix 不存在：$WINEPREFIX（先 wine-3dsmax setup-prefix）" >&2
  exit 1
}

# 3ds Max 退出时会按内存里的状态重写 consent 与 ini，运行中改等于白改，故有实例在跑就拒绝。
if [[ -n $(procscan_pids 3dsmax.exe) ]]; then
  echo "3ds Max 正在运行：关掉窗口后重跑（它会用内存里的设置覆盖这里的写入）" >&2
  exit 1
fi

python3 -I - "$WINEPREFIX/drive_c/users/$USER/AppData/Roaming/Autodesk/ADPSDK/UserConsent" "$improve" "$offers" <<'PY'
import json, os, sys, time
d, improve, offers = sys.argv[1], sys.argv[2] == '1', sys.argv[3] == '1'
want = {'ADSK_PUD_CONTRACTUAL_NECESSITY_DESKTOP': True,       # required, not optional in the dialog
        'ADSK_PUD_OPTIMIZATION_IMPROVEMENT_DESKTOP': improve,  # "Help develop new products and services"
        'ADSK_PUD_GO_TO_MARKET_DESKTOP': offers}              # "Personalize our offers"
now = int(time.time() * 1000)
for f in os.listdir(d) if os.path.isdir(d) else []:
    if not f.endswith('.json') or f in ('en.json', 'en-US.json', 'UnNamed.json'):
        continue
    p = os.path.join(d, f); c = json.load(open(p))
    if 'preferences' not in c:
        continue
    for pref in c['preferences']:
        if pref.get('consentId') in want:
            pref['optIn'] = want[pref['consentId']]; pref['lastUpdated'] = now
    c['userActionRequired'] = False
    json.dump(c, open(p, 'w'), indent=4)
    print(f"recorded consent for {c.get('userId')}")
PY

python3 -I - "$WINEPREFIX/drive_c/users/$USER/AppData/Local/Autodesk/3dsMax/2026 - 64bit" <<'PY'
import glob, os, sys

base = sys.argv[1]
SECTION, KEY, VALUE = 'WelcomeScreen', 'ShowAtStartupExt', '0'

def load(raw):
    if raw.startswith(b'\xff\xfe'):
        return raw[2:].decode('utf-16-le'), 'utf-16-le', b'\xff\xfe'
    if raw.startswith(b'\xfe\xff'):
        return raw[2:].decode('utf-16-be'), 'utf-16-be', b'\xfe\xff'
    # 其它编码按字节透明往返：只改 ASCII 键值，非 ASCII 字节原样保留，避免动到未知格式。
    return raw.decode('latin-1'), 'latin-1', b''

def dump(text, enc, bom):
    if enc == 'latin-1':
        return text.encode('latin-1')
    return bom + text.encode(enc)

def patch(text):
    nl = '\r\n' if '\r\n' in text else '\n'
    ends = text.endswith('\n')
    chunks = text.split('\n')
    if ends and chunks and chunks[-1] == '':
        chunks.pop()
    lines = [c[:-1] if c.endswith('\r') else c for c in chunks]
    sec = None
    for i, l in enumerate(lines):
        s = l.strip()
        if s.startswith('[') and s.endswith(']'):
            if s[1:-1].lower() == SECTION.lower():
                sec = i
            elif sec is not None:
                break  # 目标段已结束，key 只会出现在本段内，后面不用再看
            continue
        if sec is not None and '=' in l and l.split('=', 1)[0].strip().lower() == KEY.lower():
            lines[i] = f'{KEY}={VALUE}'
            out = nl.join(lines)
            return out + (nl if ends else '')
    if sec is None:
        lines.extend([f'[{SECTION}]', f'{KEY}={VALUE}'])
    else:
        lines.insert(sec + 1, f'{KEY}={VALUE}')
    out = nl.join(lines)
    return out + (nl if ends else '')

inis = sorted(glob.glob(os.path.join(base, '*', '3dsMax.ini')))
if not inis:
    print(f'未找到 3dsMax.ini（{base}/*/3dsMax.ini）：3ds Max 尚未首次启动，'
          f'欢迎页开关要等它首次写成 ini 再跑一遍本命令')
    sys.exit(0)

for ini in inis:
    raw = open(ini, 'rb').read()
    text, enc, bom = load(raw)
    new = patch(text)
    if new == text:
        print(f'已是 {KEY}={VALUE}：{ini}')
        continue
    open(ini, 'wb').write(dump(new, enc, bom))
    print(f'已设 {KEY}={VALUE}：{ini}')
PY
