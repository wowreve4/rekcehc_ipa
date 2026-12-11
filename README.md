# WFAPICheck

在游戏内逐条验证「当前客户端到底给了哪些 API / 事件 / CVar」，并把结果导出成可离线比对的 JSON。

- 只读探针：不写 CVar、不碰 SecureAction、不改变游戏状态
- 清单是数据：`Manifest.lua` 由仓库里的 `research/api-requirements.json` 生成
- 三种结果区分得开：**缺失**（MISSING）、**被保护**（PROTECTED）、**调用报错**（ERROR）不是一回事

## 安装

本仓库目录**改名为 `WFAPICheck`** 后整体放进：

```
World of Warcraft/_forever_/Interface/AddOns/WFAPICheck/
```

（或在上层研究仓库执行 `python3 scripts/pack_addon.py` 打成 zip。）

前提：客户端 1.60.1+（TOC `16001`，`AllowLoadGameType: forever`）。

> `Manifest.lua` 由上层仓库的 `tools/gen_manifest.py` 从
> `research/api-requirements.json` 生成，请勿手改。

## 用法

| 命令 | 作用 |
|---|---|
| `/wfapi run` | 跑脱战上下文（默认） |
| `/wfapi run combat` | 跑战斗上下文（需先进入战斗） |
| `/wfapi last` | 重看上次结果 |
| `/wfapi export` | 导出 JSON（聊天窗分块输出） |
| `/wfapi list` | 列出清单 |
| `/wfapi env` | 环境快照（build/toc/locale/姓名板距离） |
| `/wfapi clear` | 清空历史 |

## 结果码

| 状态 | 含义 | 典型原因 |
|---|---|---|
| `OK` | 调用成功且符合预期 | — |
| `MISSING` | 路径不存在 | 该版本没有这个 API |
| `NOT_CALLABLE` | 存在但不是函数 | 用错了命名空间 |
| `ERROR` | 调用抛错 | 参数不合法 / 内部错误 |
| `PROTECTED` | 被游戏拦下 | `ADDON_ACTION_BLOCKED` 或 "restricted regions" |
| `SECRET` | 返回值是 secret | 12.x 的保密值机制 |
| `MISMATCH` | 返回类型不符预期 | 例如 `GetCameraZoom` 返回了字符串 |
| `SKIPPED` | 前置条件不满足 | 没有目标 / 没有姓名板 |
| `UNAVAILABLE` | API 在，但这次无法判定 | 物品无数据、实例内坐标 nil |

`MISSING` 与 `PROTECTED` 必须分开：前者是"永远没有"，后者是"有但此刻不给"。

## 战斗上下文

有些结论只有战斗里才成立/失效，所以清单里同一个 API 会有一条 `phase = "combat"` 的条目：

```
/wfapi run          -- 脱战
/wfapi run combat   -- 先拉一只怪，再执行
```

两次结果分别存进 `WFAPICheckDB.history`（最多 10 条）。

## 导出与比对

`/wfapi export` 输出的 JSON 可以直接落盘，然后用仓库脚本比对：

```bash
python3 scripts/diff_report.py report.json --fail-on-problems
```

它会指出：清单里"必选"的项在实机上是缺失/被保护/不符，以及报告里多出来的条目。

## 加新需求

改 `research/api-requirements.json` → 跑 `python3 tools/gen_manifest.py` → `/reload`。
不要手改 `Manifest.lua`（会被覆盖）。

字段：

```json
{
  "id": "C_Item.IsItemInRange", "kind": "behavior", "probe": "item_in_range",
  "group": "distance", "required": true, "phase": "idle", "needs": ["target"],
  "why": "物品射程阶梯"
}
```

`kind`：`exists` / `call` / `event` / `cvar` / `behavior`。
`behavior` 需要在 `Probes.lua` 的 `ns.behaviors` 里有一个同名函数。
