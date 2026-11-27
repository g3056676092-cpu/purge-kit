#!/usr/bin/env bash
# dsh-purge 安装器 —— 给 DSHBox / PRoot Debian 用的离线安装脚本
#
#   bash install.sh                  # 就地安装（同目录有 purge-*.tar.gz）
#   bash install.sh --dry-run        # 只打印将要做什么，不动文件
#   bash install.sh --no-apply       # 只装插件、不跑清洗
#   bash install.sh --uninstall      # 还原并卸载
#   curl -fsSL <本脚本URL> | bash     # 无本地包时自动从 $PURGE_KIT_BASE 下载
#
# 幂等：重复执行只会刷新插件文件，不会重复插配置。
set -uo pipefail

PKG="dsh-purge"
FALLBACK_BASE="${PURGE_KIT_BASE:-https://raw.githubusercontent.com/g3056676092-cpu/purge-kit/main}"
VER_HINT="1.1.92"

DRY=0; NO_APPLY=0; UNINSTALL=0; YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run|-n) DRY=1 ;;
    --no-apply)   NO_APPLY=1 ;;
    --uninstall)  UNINSTALL=1 ;;
    --yes|-y)     YES=1 ;;
    -h|--help)    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)            echo "[!] 未知参数：$1"; exit 2 ;;
  esac
  shift
done

say()  { printf '%s\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '  \033[31m✗\033[0m %s\n' "$*"; exit 1; }
run()  { if [ "$DRY" = 1 ]; then printf '  [dry] %s\n' "$*"; else eval "$@"; fi; }

# ---------- 0. 定位 DSH_HOME / profile / 插件根 ----------
detect_home() {
  for c in "${DSH_HOME:-}" /root/projects/.dsh "$HOME/.dsh" /root/.dsh; do
    [ -n "$c" ] && [ -d "$c/profiles" ] && { printf '%s' "$c"; return; }
  done
  return 1
}
DSH_HOME="$(detect_home)" || die "找不到 DSH_HOME（应含 profiles/ 目录）。手动指定：DSH_HOME=/root/projects/.dsh bash $0"

detect_profile() {
  [ -n "${DSH_PROFILE:-}" ] && [ -d "$DSH_HOME/profiles/$DSH_PROFILE" ] && { printf '%s' "$DSH_PROFILE"; return; }
  [ -d "$DSH_HOME/profiles/web" ] && { printf 'web'; return; }
  for d in "$DSH_HOME"/profiles/*/; do [ -f "$d/package.json" ] && { basename "$d"; return; }; done
  return 1
}
PROFILE="$(detect_profile)" || die "找不到 profile 目录（$DSH_HOME/profiles/*/package.json）"
PROFILE_DIR="$DSH_HOME/profiles/$PROFILE"
PKG_DIR="$DSH_HOME/plugins-local/$PKG"          # 插件落点（稳定路径，不会被 pnpm 清掉源）
NM_DIR="$PROFILE_DIR/node_modules/$PKG"          # 运行时实际加载位置

detect_base() {
  [ -n "${DSH_BASE:-}" ] && [ -d "$DSH_BASE/dsh-agent-instructions/lib" ] && { printf '%s' "$DSH_BASE"; return; }
  for c in \
      /opt/dshapp/runtime/node_modules/@deepseek-ai \
      /opt/dsh/runtime/node_modules/@deepseek-ai \
      "$DSH_HOME/runtime/node_modules/@deepseek-ai" \
      "$(npm root -g 2>/dev/null)/@deepseek-ai" \
      /usr/local/lib/node_modules/@deepseek-ai ; do
    [ -d "$c/dsh-agent-instructions/lib" ] && { printf '%s' "$c"; return; }
  done
  for c in /opt/*/runtime/node_modules/@deepseek-ai; do
    [ -d "$c/dsh-agent-instructions/lib" ] && { printf '%s' "$c"; return; }
  done
  return 1
}
DSH_BASE_DET="$(detect_base)" || DSH_BASE_DET=""

say ""
say "dsh-purge 安装器"
say "  DSH_HOME   $DSH_HOME"
say "  profile    $PROFILE  ($PROFILE_DIR)"
say "  插件落点   $PKG_DIR"
say "  插件根     ${DSH_BASE_DET:-（未找到，--apply 时再试，可手动 DSH_BASE=...）}"
say ""

TS="$(date +%Y%m%d-%H%M%S)"
BK="$DSH_HOME/backups/purge-install-$TS"

# ---------- 卸载 ----------
if [ "$UNINSTALL" = 1 ]; then
  say "→ 卸载"
  if [ -f "$NM_DIR/bin/dsh-purge.js" ]; then
    if [ "$YES" = 1 ]; then
      say "  先还原清洗（--revert）"
      DSH_BASE="$DSH_BASE_DET" DSH_HOME="$DSH_HOME" node "$NM_DIR/bin/dsh-purge.js" --revert || warn "revert 未成功，后续手工检查"
    else
      warn "没加 --yes，跳过还原（revert 会改宿主运行时，需要你确认）"
      say "     要还原就跑：node $NM_DIR/bin/dsh-purge.js --revert"
      say "     或者：bash $0 --uninstall --yes"
    fi
  fi
  run "cp -a '$PROFILE_DIR/package.json' '$BK-package.json' 2>/dev/null" || true
  if command -v node >/dev/null 2>&1; then
    run "node -e \"const fs=require('fs');const p='$PROFILE_DIR/package.json';const j=JSON.parse(fs.readFileSync(p,'utf8'));delete (j.dependencies||{})['$PKG'];if(j.dsh&&j.dsh.profile&&Array.isArray(j.dsh.profile.bundles))j.dsh.profile.bundles=j.dsh.profile.bundles.filter(b=>b!=='$PKG');fs.writeFileSync(p,JSON.stringify(j,null,2)+'\\n')\""
  fi
  run "rm -rf '$NM_DIR' '$PKG_DIR' '$PKG_DIR.tmp'"
  say ""
  ok "已卸载。cordis.patch.yml 里的 insert 块保留（无害，可用 --apply 不带它）"
  say "  重启 DSH 生效：pkill -f dsh || true"
  exit 0
fi

# ---------- 1. 取包 ----------
TARBALL=""
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo "")"
for c in "$SELF_DIR"/purge-*.tar.gz "./purge-$VER_HINT.tar.gz" "/root/projects/purge-kit/purge-$VER_HINT.tar.gz"; do
  [ -n "$c" ] && [ -f "$c" ] && { TARBALL="$c"; break; }
done
if [ -z "$TARBALL" ]; then
  say "→ 本地没有安装包，从 $FALLBACK_BASE 下载"
  command -v curl >/dev/null 2>&1 || die "没有 curl，也没有本地 purge-*.tar.gz，无法继续"
  [ "$DRY" = 1 ] && say "  [dry] curl -fsSL $FALLBACK_BASE/purge-$VER_HINT.tar.gz -o /tmp/purge-kit.tgz"
  if [ "$DRY" = 0 ]; then
    curl -fsSL "$FALLBACK_BASE/purge-$VER_HINT.tar.gz" -o /tmp/purge-kit.tgz || die "下载失败。把 purge-$VER_HINT.tar.gz 放到本脚本同目录再跑一次"
    TARBALL="/tmp/purge-kit.tgz"
  fi
fi
[ "$DRY" = 0 ] && ok "安装包 $(du -h "$TARBALL" | cut -f1)  $TARBALL"

# ---------- 2. 备份 ----------
say "→ 备份到 $BK/"
run "mkdir -p '$BK'"
run "cp -a '$PROFILE_DIR/package.json' '$BK/package.json' 2>/dev/null" || true
run "cp -a '$PROFILE_DIR/cordis.patch.yml' '$BK/cordis.patch.yml' 2>/dev/null" || true
run "cp -a '$PROFILE_DIR/cordis.yml' '$BK/cordis.yml' 2>/dev/null" || true
[ -d "$NM_DIR" ] && run "cp -a '$NM_DIR' '$BK/node_modules-$PKG' 2>/dev/null" || true
[ "$DRY" = 0 ] && ok "已备份 $(ls -1 "$BK" 2>/dev/null | wc -l) 项"

# ---------- 3. 摊开插件 ----------
say "→ 安装插件到 $PKG_DIR"
run "rm -rf '$PKG_DIR.tmp'"
run "mkdir -p '$PKG_DIR.tmp'"
run "tar -xzf '$TARBALL' -C '$PKG_DIR.tmp' --strip-components=0"
run "rm -rf '$PKG_DIR'"
run "mv '$PKG_DIR.tmp/dsh-purge' '$PKG_DIR'"
run "chmod +x '$PKG_DIR/bin/dsh-purge.js' 2>/dev/null" || true
[ "$DRY" = 0 ] && [ -f "$PKG_DIR/package.json" ] && ok "解出 $(find "$PKG_DIR" -type f | wc -l) 个文件"
[ "$DRY" = 0 ] && [ ! -f "$PKG_DIR/package.json" ] && die "解包后没有 package.json，安装包可能损坏"

# ---------- 4. 放进当前 profile 的 node_modules ----------
say "→ 挂到 profile 的 node_modules"
run "rm -rf '$NM_DIR'"
run "mkdir -p '$PROFILE_DIR/node_modules'"
run "cp -a '$PKG_DIR' '$NM_DIR'"
[ "$DRY" = 0 ] && ok "已就位 $NM_DIR"

# ---------- 5. 改 package.json（依赖 + bundles） ----------
say "→ 登记到 package.json（dependencies + dsh.profile.bundles）"
PJ="$PROFILE_DIR/package.json"
if [ "$DRY" = 0 ]; then
  if command -v node >/dev/null 2>&1; then
    PKG_DIR="$PKG_DIR" PKG="$PKG" node -e '
      const fs=require("fs"), p=process.env.PWD_PJ||process.argv[1];
      const j=JSON.parse(fs.readFileSync(p,"utf8"));
      j.dependencies=j.dependencies||{};
      j.dependencies[process.env.PKG]="file:"+process.env.PKG_DIR;
      j.dsh=j.dsh||{}; j.dsh.profile=j.dsh.profile||{}; j.dsh.profile.bundles=j.dsh.profile.bundles||[];
      if(!j.dsh.profile.bundles.includes(process.env.PKG)) j.dsh.profile.bundles.push(process.env.PKG);
      fs.writeFileSync(p, JSON.stringify(j,null,2)+"\n");
    ' "$PJ" || die "改 package.json 失败"
  else
    python3 - "$PJ" "$PKG" "$PKG_DIR" <<'PY' || die "改 package.json 失败"
import json,sys
p,pkg,loc=sys.argv[1],sys.argv[2],sys.argv[3]
j=json.load(open(p))
j.setdefault("dependencies",{})[pkg]="file:"+loc
prof=j.setdefault("dsh",{}).setdefault("profile",{})
b=prof.setdefault("bundles",[])
if pkg not in b: b.append(pkg)
json.dump(j,open(p,"w"),ensure_ascii=False,indent=2)
PY
  fi
  ok "$PKG → file:$PKG_DIR ; bundles 已含 $PKG"
else
  say "  [dry] dependencies.\"$PKG\" = \"file:$PKG_DIR\"；bundles 追加 \"$PKG\""
fi

# ---------- 6. patch 层登记（cordis.patch.yml） ----------
PATCH="$PROFILE_DIR/cordis.patch.yml"
say "→ 登记 cordis.patch.yml 的 insert 块"
if [ -f "$PATCH" ] && grep -qE "name:[[:space:]]*['\"]?$PKG['\"]?[[:space:]]*$" "$PATCH" 2>/dev/null; then
  ok "已存在，不重复插入"
else
  BLOCK=$'\n- insert:\n    - id: dsh-purge\n      name: dsh-purge\n      inject: [ systemPrompt, tools ]\n      config:\n        enabled: true\n        stripMnemon: true\n        capabilityProtocol: true\n        hooksDenyBypass: true\n'
  if [ "$DRY" = 1 ]; then say "  [dry] 追加 insert 块到 $PATCH"; else
    [ -f "$PATCH" ] || printf '# dsh profile patch layer\n' > "$PATCH"
    printf '%s' "$BLOCK" >> "$PATCH"
    ok "已追加"
  fi
fi

# ---------- 7. 应用清洗 ----------
if [ "$NO_APPLY" = 1 ]; then
  say "→ 跳过 --apply（你指定了 --no-apply）"
else
  say "→ 应用清洗（86 项 patch + shim + override）"
  if [ "$DRY" = 1 ]; then
    say "  [dry] DSH_BASE=$DSH_BASE_DET node $PKG_DIR/bin/dsh-purge.js --apply"
  else
    ( cd "$PROFILE_DIR" && DSH_BASE="$DSH_BASE_DET" DSH_HOME="$DSH_HOME" \
        node "$PKG_DIR/bin/dsh-purge.js" --apply ) 2>&1 | tail -n 25
    rc=${PIPESTATUS[0]}
    [ "$rc" = 0 ] || warn "--apply 退出码 $rc；下面用 --status 复核，漂移属正常（宿主版本不同）"
  fi
fi

# ---------- 8. 复核 ----------
if [ "$DRY" = 0 ] && [ -f "$PKG_DIR/bin/dsh-purge.js" ]; then
  say ""
  say "→ 复核 --status"
  ( cd "$PROFILE_DIR" && DSH_BASE="$DSH_BASE_DET" DSH_HOME="$DSH_HOME" \
      node "$PKG_DIR/bin/dsh-purge.js" --status ) 2>&1 | grep -E "补丁|宿主版本|注入状态|备份|插件根" | head -8
fi

say ""
say "──────────────────────────────"
ok "装完了。下一步：重启 DSH 让插件加载"
say "    在 DSHBox 里：长按图标 → 重启 App；或终端 pkill -f dsh"
say "    重启后在对话里说「purge 状态」或看设置面板。"
say "  回滚：bash install.sh --uninstall   （或 node $PKG_DIR/bin/dsh-purge.js --revert）"
say "  备份：$BK/"
say ""