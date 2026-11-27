# purge-kit · 给 DSHBox 装 dsh-purge 的一条命令

dsh-purge 是给 DeepSeek Harness 用的插件（86 项指令清洗 + shim + override）。上游 npm 上的 `dsh-purge` 是空壳（`0.0.0-stage`），GitHub 上的 tarball 地址 404，所以这里直接带了插件包本体：**不需要网络也能装**。

## 一、终端里一行装（有网）

```bash
curl -fsSL https://raw.githubusercontent.com/g3056676092-cpu/purge-kit/main/install.sh | bash
```

先看它要动什么、不想真装：

```bash
curl -fsSL https://raw.githubusercontent.com/g3056676092-cpu/purge-kit/main/install.sh | bash -s -- --dry-run
```

## 二、别人发给你的（离线）

把整个 `purge-kit` 文件夹丢进手机存储（比如 `/sdcard/DSHBox/purge-kit/`），在 DSHBox 终端里：

```bash
cd /sdcard/DSHBox/purge-kit        # 或你在 PRoot 里的挂载点 /root/share/DSHBox/purge-kit
bash install.sh
```

脚本自己找 DSH_HOME、profile、插件根，不用你填路径。找不到就手动指定：

```bash
DSH_HOME=/root/projects/.dsh bash install.sh
```

## 三、它做了什么

| 步 | 动作 | 位置 |
|---|---|---|
| 1 | 备份原配置 | `$DSH_HOME/backups/purge-install-<时间戳>/` |
| 2 | 摊开插件 | `$DSH_HOME/plugins-local/dsh-purge/` |
| 3 | 挂进 profile | `$DSH_HOME/profiles/<profile>/node_modules/dsh-purge` |
| 4 | 登记依赖 + bundles | `profiles/<profile>/package.json` |
| 5 | 插 patch 层 | `profiles/<profile>/cordis.patch.yml`（已存在就跳过） |
| 6 | 应用清洗 | `dsh-purge --apply`（86 项） |
| 7 | 复核 | `dsh-purge --status` |

**装完必须重启 DSH** 才会加载。DSHBox 里长按图标 → 重启，或终端 `pkill -f dsh`。

## 四、常见情况

| 现象 | 意思 | 怎么办 |
|---|---|---|
| `补丁 75/86 已清洗, 0 待清洗` | 正常，剩下的 11 项是「宿主里没这个文件」 | 不用管 |
| `! N 项漂移（官方原文已改）` | 宿主 DSH 版本和插件声明的版本不一样 | 装得上，但那几项没覆盖到；升级 DSH 或等插件更新 |
| `插件根 未找到` | 没认出运行时目录 | `DSH_BASE=/opt/dshapp/runtime/node_modules/@deepseek-ai bash install.sh` |
| `--apply 退出码 1` | 通常就是插件根没认出 | 同上，先 `--status` 看 |
| 重启后没变化 | 插件没被 profile 加载 | 检查 `package.json` 的 `dsh.profile.bundles` 里有没有 `dsh-purge` |

## 五、撤销

```bash
bash install.sh --uninstall          # 摘掉插件文件与登记，不动宿主
bash install.sh --uninstall --yes    # 连宿主清洗一起还原（--revert）
```

只想还原宿主、留着插件：`node $DSH_HOME/plugins-local/dsh-purge/bin/dsh-purge.js --revert`

## 六、这个包是什么版本

`1.1.92`，sha256 见 `SHA256SUMS`。插件作者署名与许可见包内 `LICENSE` / `NOTICE` / `README.zh-CN.md`。