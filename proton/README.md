# 在 Proton（dwproton）下使用 zzz-touch-unlocker

这个目录是 **Proton/dwproton 移植** 的产物：一个 POSIX 启动器 + 一个“事后注入”工具，用来在
Linux 上把 `zzz-touch-hook.dll` 装进已经跑起来的《绝区零》进程。

它固定使用系统里的 dwproton，不再自带 Wine runner，也不再读取 sleepy-launcher 的
`game.wine.*` 配置：

| 项目 | 默认值 | 覆盖方式 |
|---|---|---|
| dwproton 启动器 | `/usr/bin/dwproton` | `--dwproton` / `ZZZ_DWPROTON` |
| Proton 运行时根目录 | `/usr/share/steam/compatibilitytools.d/dwproton` | `--proton-dir` / `ZZZ_PROTON_DIR` |
| compat data | `${XDG_DATA_HOME:-~/.local/share}/proton-pfx/${SteamAppId:-0}` | `--prefix` / `ZZZ_COMPAT_DATA` / `STEAM_COMPAT_DATA_PATH` |
| prefix | `<compat data>/pfx` | 随 compat data 推导 |

原生 Windows 的用法（`zzz-touch-unlocker.exe`：挂起创建 → 注入 → 恢复）现在故意不放进
`dist/proton/`，并在检测到 Wine/Proton 时返回退出码 4。这是**支持边界**，不是已证实的
技术不可能；此前"原生启动器在结构上不可用"的解释已在 2027-01-01 复核后撤回。

---

## 1. 启动模型（2027-01-01 复核修订）

**已撤回的旧说法**：旧版本这里声称"HoYoKProtect 只在游戏是 wineserver 第一个客户时加载驱动；
任何更早的 prefix 客户端（`wine cmd`、helper、原生启动器等）都会让游戏在约 5 秒后
`NtRaiseHardError 0x50000018` 退出"，并据此认为注入器作为"第二个客户"必致启动失败。
该因果在复核中无法复现，并被下列反例推翻。

复核环境：dwproton 11.0-20、绝区零国服 3.4.0、原神国服 7.3.0（均在全新的临时前缀拷贝上测试，
真实前缀未参与）。已核实：

- dwproton/Proton 默认会通过自己的内置 `steam.exe` stub 启动目标：Proton 的 run 路径执行
  `wine c:\windows\system32\steam.exe <target>`，stub `CreateProcess` 目标并等待其直接子进程。
  当前环境下这类游戏需要进程树里有一个活的 `C:\windows\system32\steam.exe` 祖先进程。
- 经 dwproton 的合法启动链全部带这个祖先：dwproton 直接启动游戏、先 `wine cmd /c exit`
  预热 prefix 再经 dwproton 启动、由 Proton stub 拉起的 Wine helper 挂起创建并恢复游戏，
  均能通过启动阶段。
- 没有这个祖先的裸运行时 `wine` 启动在原神上约 5 秒失败：`driverError.log` 为
  `initDriver Failed: Error [4,643,0]`，日志里有 `ZwLoadDriver ... HoYoProtect: c0000355` →
  `NtRaiseHardError 0x50000018`。
- 在 Proton `steam.exe` stub 祖先成立时，Wine helper 用
  `CreateProcessW(CREATE_SUSPENDED)` 创建游戏，提前 `OpenProcess` 拿
  `VM_READ|VM_WRITE|VM_OPERATION|QUERY_INFORMATION`（0x438）、0x400、0x10043a，
  做 `VirtualQueryEx`，再 `ResumeThread`：原神三组均通过 40 秒；ZZZ 的挂起创建组也通过。
  因此"CreateProcessW/挂起创建在 Wine 下必崩"和"提前拿 VM 句柄必崩"均不成立。

| 场景（临时前缀） | 结果 |
|---|---|
| ZZZ：先行 `wine cmd /c exit` 再经 dwproton 启动 | 5/5 通过（30 秒观察窗） |
| ZZZ：冷启动直接经 dwproton | 4/5 通过；1 次 12 秒失败，签名同 `c0000355` + `0x50000018`，原因未查明 |
| ZZZ：dwproton → Wine helper 挂起创建/恢复 → 游戏 | 通过 45 秒，进入 CEF 初始化 |
| 原神：dwproton 直接启动 | 通过 40 秒 |
| 原神：裸运行时 wine 直接启动（无 steam stub 祖先） | 5 秒失败，`initDriver Failed: Error [4,643,0]` |
| 原神：dwproton → Wine helper，挂起创建 + 提前 VM/Query 句柄 + `VirtualQueryEx` + 恢复 | 三组均通过 40 秒 |

**尚未验证**：真实原生 Windows 启动器二进制在 Wine/Proton 下的行为；真实 hook DLL
在不同注入时机的效果；旧版本 7.0/7.2 的测量。当前代码仍保持原有启动路径：`clean` 是运行卫生，
`waitforexitandrun` 仍然正确；等待宽限（默认 6000ms）的旧"反作弊保护期"依据未经证实，
仅作为 hook 时序的保守等待保留。下一步的代码与测试修正见仓库根目录
[CORRECTION_PLAN.md](../CORRECTION_PLAN.md)。

---

## 2. 启动顺序模型

```
zzz-touch-unlocker run
   │
   ├─ 1. clean      运行时 wineserver -k 杀掉该 prefix 的所有客户端，确认清零
   │                 （运行卫生，不是反作弊硬性要求；--no-clean 可跳过）
   ├─ 2. launch     cd <game dir> && STEAM_COMPAT_DATA_PATH=<compat> SteamAppId=<id> \
   │                  /usr/bin/dwproton waitforexitandrun ZenlessZoneZero.exe
   │                  （Proton 先启动内置 steam.exe stub，再由它拉起游戏）
   ├─ 3. wait       等游戏镜像被映射（在 /proc 里按 WINEPREFIX=<compat>/pfx 匹配）
   ├─ 4. guard      等待启动宽限，最多 --grace-ms（默认 6000ms）：
   │                   · winedevice.exe 出现
   │                   · 或 Player.log 被本次启动更新（Unity 已开始初始化）
   │                   · 或 grace 到点
   │                 这是 hook 时序的保守等待；旧"保护期/第二个客户端"解释已撤回
   └─ 5. attach     WINEPREFIX=<compat>/pfx <runtime>/files/bin/wine \
                      zzz-touch-inject.exe --name <game> --dll ... --mode 0|1
                      → 注入器写 zzz-touch-mode.txt，再 LoadLibraryW(钩子)
```

第 3 步不能只看进程名：dwproton/Proton 的启动链可能 fork 中间进程，真正的游戏由它拉起，
只有镜像映射是可靠的“游戏已加载”信号。prefix 客户端通过 `/proc/<pid>/environ` 中的
`WINEPREFIX=<compat>/pfx` 精确匹配。
同理，Linux pid ≠ Windows pid，所以注入器用 Toolhelp 按镜像名找目标（`--name`），
`--pid` 只在明确知道 Windows 侧 pid 时才用。

第 4 步保留为保守的启动宽限。旧文档认为"注入太早 = 在保护期里当第二个客户 = 游戏自杀"，
2027-01-01 复核未支持该机制；但真实 hook 的早期挂载需要赶在 Unity 初始化之前，
实际注入时机的取舍仍待真机验证，因此暂不删除该等待或改动默认值。

模式只由 `zzz-touch-inject.exe --mode` 写入 `zzz-touch-mode.txt`；POSIX 启动器不再直接写它。
钩子侧读取顺序仍是环境变量优先，其次模式文件；日志里会打一行
`NTR_HOST proton=<版本> modeSource=ENV|FILE`。

prefix 的进程视图、查找、清理和状态字段集中在 `prefix-session.sh`，接口为
`session_clients` / `session_find_game` / `session_clean` / `session_status`；
启动器只负责运行时选择、启动顺序、启动宽限等待和注入编排。

---

## 3. 构建

```bash
sudo apt install mingw-w64 cmake ninja-build     # 一次就够
scripts/build-proton.sh                          # → dist/proton/
```

产物：

| 文件 | 用途 |
|---|---|
| `zzz-touch-hook.dll` | 钩子本体（和 Windows 版同一份源码，静态链接 C++ 运行时） |
| `zzz-touch-inject.exe` | 事后注入器，Proton 下由启动器调用 |
| `zzz-touch-unlocker` | POSIX 启动器（本目录脚本） |
| `prefix-session.sh` | 启动器 source 的 prefix 会话模块 |
| `zzz-touch-selftest.sh` | 端到端冒烟测试（合成目标，不需要游戏） |
| `check-dwproton-touch.sh` | `WM_TOUCH` 能力探针 |
| `zzz-touch-unlocker.exe` | 原生启动器，**故意不放进 `dist/proton`**，避免被误用 |

游戏路径和区服默认可从 sleepy-launcher 的 `config.json` 读取，但启动器不会从该配置读取
Wine runner、bin 目录或 prefix；运行时只来自上面的默认路径或环境变量/参数。

---

## 4. 用法

```bash
# 看检测结果（不改任何东西，建议第一步就跑这个）
dist/proton/zzz-touch-unlocker status

# 正常启动：清 prefix → 经 dwproton 起游戏 → 等启动宽限 → 注入
dist/proton/zzz-touch-unlocker run

# 桌面 UI
dist/proton/zzz-touch-unlocker run -m 0

# 游戏已经在跑（比如从启动器启动的），只补一次注入
dist/proton/zzz-touch-unlocker attach

# 只清 prefix，不开游戏
dist/proton/zzz-touch-unlocker clean

# 交给游戏的参数照常透传
dist/proton/zzz-touch-unlocker run -- -screen-fullscreen 0

# 非默认 compat data / 运行时
dist/proton/zzz-touch-unlocker run --prefix ~/.local/share/proton-pfx/17330
dist/proton/zzz-touch-unlocker status --proton-dir ~/path/to/dwproton
```

常用选项：

| 选项 | 说明 |
|---|---|
| `-m, --mode 0\|1` | 0 = 桌面 UI，1 = 手机 UI（默认 1） |
| `--grace-ms N` | 启动宽限最长等待（默认 6000）。注入晚了导致钩子拿不到早期函数，就调小；不是已证实的反作弊硬性要求 |
| `--wait-ms N` | 等待游戏进程出现的最长时间（默认 120000） |
| `--edition china\|global` | 选国服/国际服路径（默认读启动器配置） |
| `--game / --prefix` | 手工覆盖游戏路径 / compat data |
| `--proton-dir / --dwproton` | 手工覆盖 Proton 运行时 / dwproton 启动器 |
| `--no-clean` | 不杀已有 prefix 客户端；用于保留/调试已有会话。旧"必须干净否则反作弊不加载"的警告已撤回 |
| `--no-inject` | 只起游戏，不注入（对比实验用） |
| `--dry-run` | 只打印将执行的命令 |
| `--env K=V` | 额外传给游戏的环境变量（可重复，如 `--env MANGOHUD=1`） |

`--prefix` 传 compat data 目录（大写的 `pfx/` 的父目录）。如果传的是
`<compat data>/pfx` 且其中有 `drive_c`，启动器会自动取父目录作为 compat data。

退出码：`0` 成功，`1` 参数/预检失败，`2` 游戏提前退出（先查 game.log / Proton 日志确认原因），
`3` 注入失败，`4` prefix 没清干净。

### 和启动器的关系

`run` 会**绕过 sleepy-launcher** 直接经 `dwproton waitforexitandrun` 启动游戏。这会丢掉
启动器附加的东西（MangoHUD、gamemode、`game.environment`），DXVK 不受影响
（DXVK 由 dwproton 运行时/prefix 提供）。想要启动器那些增强，可以：

```bash
dist/proton/zzz-touch-unlocker clean            # 可选：先清理残留进程
sleepy-launcher                                 # 在启动器里点启动（需确保游戏经 dwproton 启动）
dist/proton/zzz-touch-unlocker attach           # 进游戏后再补注入
```

旧文档“启动器本身不能是 prefix 客户”的限制同样出自已撤回的 first-client 模型。实际要求是
游戏经 dwproton/Proton 启动（从而带有内置 `steam.exe` stub 祖先），而 `attach` 要使用与那次
启动相同的 compat data（`--prefix` 或 `STEAM_COMPAT_DATA_PATH`）。

---

## 5. 日志与验证

- 日志根目录：默认是 dll 所在目录，可用 `--log-dir` 改
- 钩子日志：`<日志根目录>/logs/touch-YYYYMMDD-HHMMSS.log`
- 游戏 stdout/stderr：`<日志根目录>/game.log`（可用 `--game-log` 单独指定）

一次成功的启动应该看到：

```
game pid 12345 is up (0s)
anti-cheat stage cleared after 2345ms (signal: winedevice)
injecting hook into ZenlessZoneZero.exe (Proton pid space; unix pid 12345)
  zzz-touch-inject (proton=11.0)
    dll    = Z:\...\zzz-touch-hook.dll
    mode   = 1 (MOBILE) -> Z:\...\zzz-touch-mode.txt
    target = ZenlessZoneZero.exe (pid=12345)
    injected OK
hook log: .../logs/touch-....log
hook result: NTR_READY
```

钩子日志里应当依次出现：

```
NTR_HOST proton=11.0 modeSource=FILE dllDir=Z:\...
NTR_MODE mode=1 target=MOBILE liveLayoutPlatform=1
LTR_INPUT_LOCATED ... / UIR_LAYOUT_LOCATED ... / UIR_LAYOUT_OVERRIDE_RESULT state=PATCHED
NTR_READY touchInput=LEGACY_NATIVE liveLayoutPlatform=1 ...
```

没有 `NTR_READY` 就是最需要关注的信息，见下一节。

---

## 6. 故障排查

**`dwproton launcher not found` / `dwproton wine not found`**
默认路径不存在时，用 `--dwproton FILE` / `ZZZ_DWPROTON` 指定启动器，用
`--proton-dir DIR` / `ZZZ_PROTON_DIR` 指定包含 `files/bin/wine` 的运行时根目录。

**点完启动，5 秒内没有窗口就退出了**
先确认游戏是否经过 dwproton/Proton（或带 steam.exe stub 的启动链）启动，并查看 Proton 日志：
裸运行时 `wine` 缺少 `C:\windows\system32\steam.exe` 祖先进程时，会在约 5 秒内以
`ZwLoadDriver ... HoYoProtect: c0000355` → `NtRaiseHardError 0x50000018` /
`initDriver Failed: Error [4,643,0]` 失败。旧文档把原因归为"第二个 prefix 客户端"，
该结论已在 2027-01-01 复核中撤回。仍可用下面的命令排查残留客户端：

```bash
pgrep -af 'wineserver|winedevice'            # 有输出说明 prefix 是“热”的
dist/proton/zzz-touch-unlocker status        # prefix clients 必须是 none
```

`clean`/`status` 是运行卫生工具，不是反作弊启动条件。

**`injection failed` / `target process not found`**
国际服/测试服的镜像名不是 `ZenlessZoneZero.exe` 时，用 `--name` 指向真实镜像名：

```bash
grep -l ZenlessZone /proc/*/maps            # 确认镜像名
dist/proton/zzz-touch-unlocker attach --name ZenlessZoneZero.exe
```

`--pid` 接受的是 **Windows 侧 pid**（注入器打印的 `target = ... (pid=...)`），
不是 `pgrep` 得到的 Linux pid。`attach` 只在当前 prefix 的客户端里查找目标；
从别的 compat data 启动的游戏，用 `--prefix` 指到对应目录。

**钩子写了 `NTR_ABORT ... missing/invalid launcher mode`**
`zzz-touch-mode.txt` 没写进去。检查 `--dll` 指向的目录是否可写；
注入器打印的 `mode ->` 行会显示它写在哪。

**钩子写了 `NTR_ABORT layout finalize failed`**
60 秒内没找到 layout 特征。定位预算是 `ZZZ_TOUCH_FINALIZE_TIMEOUT_MS`（默认 60000，测试里会调小）。
游戏版本不匹配或注入到了一个空白宿主上时会这样。

**钩子写了 `NTR_ABORT early override arm failed`**
注入太晚，Unity 已经初始化完，早期钩子没挂上。把 `--grace-ms` 调小（比如 `2000`）重试。
如果一直失败，说明 hook 早期挂载所需的时机与当前默认等待不匹配，需要看 `signal:` 那一行
是什么触发的；旧"反作弊保护期"解释已撤回，这里只是 hook 时序的经验问题。

**注入成功但界面没变**
`NTR_READY` 里有 `liveLayoutPlatform` 和 `layoutFieldOffset`，对照原生分支的日志确认字段偏移
没被新版本改掉；模式文件是否真的是 `1`；以及确认游戏进程是这次新起的
（老的 `Player.log` 会误导判断）。

**`prefix still has clients`**
有进程拒绝退出（比如另一个 prefix 的 `wineserver` 被错误匹配 —— 本脚本按 `WINEPREFIX`
精确匹配，不会误杀）。用 `--pid` 手工 `kill`，或者重启一次桌面会话。

---

## 7. 已知限制

- **实机验证状态**：2027-01-01 复核已验证 dwproton 可以直接拉起绝区零 3.4.0 主进程并进入
  CEF 初始化（带 steam stub 祖先，含预热前缀与挂起创建的 Wine helper 场景）；但该轮**没有**
  在真机上重新跑一遍完整的 `zzz-touch-inject.exe` 注入链路。合成目标自测仍只证明清理、
  进程发现、`LoadLibraryW`、钩子自举、模式文件与日志可用；真机完整启动仍需
  `status` → `run` → 看 `NTR_READY`。待办与验收见 [CORRECTION_PLAN.md](../CORRECTION_PLAN.md)。
- **`--grace-ms` 是经验值**：默认 6 秒。它现在只是启动宽限（旧"反作弊保护期"解释已撤回），
  主要影响 hook 的挂载时机；真实注入时序待复测。
- **不改 prefix 本身**：本分支不碰 DXVK 配置、不改 `config.ini`、不写注册表、不动游戏文件；
  唯一写入 compat data 之外的是 `<dll 目录>/zzz-touch-mode.txt` 和日志目录。
  首次启动时由 dwproton 自己初始化 compat data。
- **原生 Windows 流程零变化**：`zzz-touch-unlocker.exe` 只是把注入实现挪进了
  `launcher/inject.cpp`，并在检测到 Wine/Proton 时直接拒绝运行（给出这条规则的提示），
  避免有人误用后以为“注入成功但游戏闪退”。

---

## 8. 相关文件

| 路径 | 作用 |
|---|---|
| `launcher/inject.{h,cpp}` | 进程查找、Wine/Proton 检测、`LoadLibraryW` 注入、模式文件读写 |
| `launcher/inject_main.cpp` | `zzz-touch-inject.exe` 命令行入口（唯一写模式文件的入口） |
| `launcher/main.cpp` | 原生启动器（含 Wine/Proton 拒绝分支） |
| `hook/touch_hook.cpp` | 模式来源：环境变量 → 模式文件；`NTR_HOST proton=` 日志 |
| `proton/zzz-touch-unlocker` | POSIX 启动器：运行时选择、启动顺序、启动宽限、注入编排 |
| `proton/prefix-session.sh` | prefix 会话模块：clients / find_game / clean / status |
| `scripts/build-proton.sh` | MinGW 交叉构建 + 暂存到 `dist/proton` |
| `scripts/check-dwproton-touch.sh` | 一键跑 `WM_TOUCH` 探针，给当前 dwproton 出 PASS/FAIL |
| `cmake/mingw-w64-x86_64.cmake` | 交叉工具链文件 |
| `proton/zzz-touch-selftest.sh` | 端到端冒烟测试（合成目标，不需要游戏） |
| `proton/touch-probe.c` | `WM_TOUCH` 能力探针 |
| `proton/uinput-tap.c` | 经 `/dev/uinput` 合成一次真实触摸（自检用，不需要人动手） |

---

## 9. dwproton 与触摸能力

**触摸能不能用，取决于运行时 `win32u` 有没有实现触摸窗口 API，和本项目无关。**
上游 Wine 的 `NtUserIsTouchWindow` 是 `@ stub -syscall`，`WM_TOUCH` 只有宏定义没有发送方；
部分下游构建补了这套实现。系统 dwproton 是否可用，先跑探针：

```bash
dist/proton/check-dwproton-touch.sh              # 测试当前系统 dwproton
dist/proton/check-dwproton-touch.sh --manual     # 不想用 uinput 时，自己用手点窗口
dist/proton/check-dwproton-touch.sh --keep       # 保留探针 prefix 方便排查
```

退出码 0 = 能送触摸，1 = 不能，2 = 用法/环境问题。探针通过运行时自带的
`files/bin/wine` 启动；如果 `win32u` 这一环是 stub，游戏里 `Input.touchCount` 恒为 0，
摇杆就拖不动 —— 这种情况需要更新 dwproton 或换一个实现了触摸窗口 API 的运行时，
hook 层改不了这件事。
