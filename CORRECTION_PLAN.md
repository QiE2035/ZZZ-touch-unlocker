# ZZZ-touch-unlocker 启动模型复核与修正方案（2027-01-01）

**状态**：本轮已完成文档与源码注释的纠正；**未改动程序逻辑、未改动对外输出字符串、未提交 git**。
本文件是给后续新会话的独立交接：先读本文件与 `proton/README.md`，再按第 4 节执行。

## 1. 背景

此前项目文档/注释把 `dwproton` 下启动与注入失败归因于"HoYoKProtect 只在游戏是
wineserver 第一个客户端时加载驱动；任何更早客户端或第二个客户端都会让游戏约 5 秒后
`NtRaiseHardError 0x50000018` 退出"。2027-01-01 的受控复核推翻了这个因果模型，因此需要
修正文档，并为后续代码/测试改动留下明确方案。原结论最集中的位置是 `AGENTS.md`、
`proton/README.md`、两份顶层 README，以及 `proton/zzz-touch-unlocker`、
`launcher/main.cpp`、`launcher/inject_main.cpp` 的注释。

## 2. 已核实事实（复核环境：dwproton 11.0-20、绝区零国服 3.4.0、原神国服 7.3.0）

测试使用真实前缀的独立临时拷贝（不碰 `~/.local/share/proton-pfx/0`），以
`driverError.log`、Proton/wine 日志 marker、进程存活情况判定。

| 场景 | 结果 |
|---|---|
| ZZZ：新前缀直接 `dwproton waitforexitandrun ZenlessZoneZero.exe`（冷启动） | 4/5 通过；1 次 12 秒失败（Z0），签名同下，原因未查明 |
| ZZZ：先 `wine cmd /c exit` 预热前缀，再经 dwproton 启动 | 5/5 通过（观察 30–45 秒，游戏与 steam stub 存活，CEF 子进程启动） |
| ZZZ：dwproton → Wine helper `CreateProcessW(CREATE_SUSPENDED)` → `ResumeThread` → 游戏 | 通过 45 秒，游戏+CEF 存活 |
| 原神：经 dwproton 直接启动 | 通过 40 秒 |
| 原神：裸运行时 `wine YuanShen.exe`（进程树中没有 Proton 的 steam.exe stub 祖先） | 5 秒失败；`driverError.log`：`initDriver Failed: Error [4,643,0]` |
| 原神：dwproton → Wine helper 挂起创建、提前 `OpenProcess` + `VirtualQueryEx`、再恢复 | 0x438 / 0x400 / 0x10043a 三组均通过 40 秒 |

关键结论：

1. **决定成败的是进程树里有一个活的 `C:\windows\system32\steam.exe` 祖先进程**。
   dwproton/Proton 的 run 路径会先执行
   `wine c:\windows\system32\steam.exe <target>`（Proton 内置 stub），
   stub 用 `CreateProcess` 拉起目标并等待其直接子进程。经 dwproton 的启动链都带这个祖先。
   没有这个祖先的裸运行时 wine 在原神上实测失败（ZZZ 的裸 wine 未单独重测）。
2. **"游戏必须是 wineserver 第一个客户端 / 任何更早客户端都会杀游戏"不成立。**
   `wine cmd /c exit` 预热前缀后 5/5 通过；Wine helper 挂起创建并恢复也通过。
3. **"`CreateProcessW` / 挂起创建 / 提前 OpenProcess 拿 VM 权限会杀游戏"不成立。**
   在 dwproton 的 steam stub 祖先下，原神三组提前句柄（0x438、0x400、0x10043a）和
   挂起创建组均通过；ZZZ 挂起创建组也通过。失败签名里出现 `c0000355` / `0x50000018`
   是真的（裸 wine 原神 G1 与 ZZZ 冷启动 Z0 均出现），但不能归因于上述机制。
4. **仍未知 / 未验证**：
   - Z0 那次冷启动 12 秒失败为什么发生（远端安全配置/QUIC 时序只是猜测，无直接证据）；
   - 真实 Windows 原生启动器 `zzz-touch-unlocker.exe` 在 Wine/Proton 下的二进制行为；
   - 真实 hook DLL 在不同注入时机的行为（本轮没有跑真实 `zzz-touch-inject.exe` 注入）；
   - 旧版本 7.0 / 7.2 的历史测量（当前环境为 ZZZ 3.4.0）。
5. **当前代码路径仍然可用**：`run` 清 prefix → `dwproton waitforexitandrun` → 等待宽限 →
   `attach` 注入。其中 `clean` 是运行卫生、不是反作弊硬性要求；6000ms 宽限是 hook 时序的
   保守等待，旧"反作弊保护期"依据未证实。保留它们不代表旧因果成立。

失败签名（供对照日志）：

```text
driverError.log: initDriver Failed: Error [4,643,0].
fixme:kmdf:kmdf_LibraryCommission stub
fixme:wdfldr:WdfVersionUnbind L"\\Registry\\Machine\\System\\CurrentControlSet\\Services\\HoYoProtect" ... stub!
err:ntdll:... ZwLoadDriver ... HoYoProtect: c0000355
fixme:ntdll:NtRaiseHardError 0x50000018
```

## 3. 本轮已修改的文档/注释

- `AGENTS.md`：运行模型改为"steam.exe 祖先 + 已撤回的 first-client 模型"；明确 clean 为
  运行卫生、旧因果不得重新引入；补充未复核边界和本文件入口。
- `README.md`、`README_zh_CN.md`：Linux/Proton 章节改写，撤回"第二个客户端/首个客户端握手"
  解释，说明原生启动器拒绝是支持边界，记录复核事实与方案入口。
- `proton/README.md`：第 1、2 节整体重写为 2027-01-01 复核模型与证据表；故障排查、
  `--grace-ms`/`--no-clean`/退出码说明、与 sleepy-launcher 组合说明、实机验证状态同步修正。
- 源码注释（**仅注释**）：
  - `launcher/main.cpp`（Wine 拒绝分支上方注释）
  - `launcher/inject_main.cpp`（文件头注释）
  - `proton/zzz-touch-unlocker`（文件头注释、步骤 2 上方注释）
  - `proton/zzz-touch-selftest.sh`（文件头与状态检查注释）
- 以下**用户可见输出字符串尚未改**（本轮为只改文档/注释，见第 4 节 P1）：
  `proton/zzz-touch-unlocker` 的 usage heredoc（第 71、86 行）、
  `die`/`say` 中的 `first client`、`anti-cheat stage`、`protect kill?` 等（约第 360、367、
  371、375、417、431 行；以当前文件为准），`launcher/main.cpp` 的 `wprintf` 输出
  （第 159–163 行左右），
  以及 `proton/zzz-touch-selftest.sh` 第 206 行对 `anti-cheat stage cleared` 的 grep。

## 4. 后续待实施改进（按优先级）

### P1. 用户可见输出与测试文案对齐（低风险，先做）

- 改 `proton/zzz-touch-unlocker` 输出字符串：
  - usage 第 71 行 `launch the game (first client)` → 如 `launch the game via dwproton`；
  - usage 第 86 行 `anti-cheat stage` → `startup grace`；
  - 第 364 行 prefix 不干净报错去掉 `the game must be the first client`，改为提示
    `prefix still has clients; pass --no-clean only for a deliberate existing session`；
  - 第 371 行 `starting the game (first client via dwproton)` → `starting the game via dwproton`；
  - 第 375 行 `once the anti-cheat stage finished` → `after the startup grace`；
  - 第 417 行 `game exited during the anti-cheat stage (protect kill?)` → 改为
    `game exited during startup grace`（先看 `$GAME_LOG_FILE`）；
  - 第 431 行 `anti-cheat stage cleared after ...` → `startup grace ended after ... (signal: ...)`。
  - 若不改第 431 行，可保留其字面量但要确认 selftest 第 206 行同步；推荐一起改名为 grace。
- 改 `launcher/main.cpp` 第 159–163 行 `wprintf`：去掉 `requires the game to be the first prefix client`
  与 `launch-ordering rules`，说明这是当前未在 Wine 下验证、故意保留的支持边界；
  指向 `proton/zzz-touch-unlocker` 与 `proton/README.md`。退出码 4 语义不变。
- 同步 `proton/README.md` 的日志示例（约第 204 行 `anti-cheat stage cleared` 等）与 selftest 期望文本。
- 验收：`grep` 项目文档与脚本输出无"游戏必须是首个客户端 / 注入太早=游戏自杀"式断言；
  `bash -n` 通过；selftest 文案匹配；未改行为。

### P2. 明确 `clean` / `--no-clean` 的运行卫生语义

- 保留 `clean` 为默认（清理旧游戏/旧注入器/残留 wineserver 的可靠方式），但文档与用法中不要再
  把它写成反作弊启动条件；`--no-clean` 不再是"反作弊危险开关"，应说明真实风险是**残留进程/
  旧模式文件/旧日志可能干扰本次会话**。
- 复核已验证：先 `wine cmd /c exit` 再经 dwproton 启动 5/5 通过（ZZZ 3.4.0、dwproton 11.0-20）；
  因此清理逻辑本身不改也能工作。若后续想优化 `clean` 的性能/误杀，单独立项并有测试。
- 验收：文档与 `usage()`/`README` 一致；一次带已有 `wine cmd` 会话的 `--no-clean` 实机验证
  （游戏启动 + 注入后 `NTR_READY`）。

### P3. 重新评估 `--grace-ms` 等待与 hook 注入时机（需真机，风险最高）

- 现状：`cmd_run` 在第 4 步等到 `winedevice.exe` 出现、或 `Player.log` 更新、或 `--grace-ms`
  到点（默认 6000ms）才 attach。旧原因（"注入太早 = 保护期里第二个客户端 = 游戏自杀"）
  已撤回；但项目自身代码说明 hook 必须赶在 Unity 初始化前挂载早期钩子，太晚会出现
  `NTR_ABORT early override arm failed`。两件事需要实测权衡。
- 计划矩阵（真实绝区零 3.4.0，临时前缀拷贝，真实 `zzz-touch-inject.exe` + `zzz-touch-hook.dll`）：
  - `--grace-ms 0`（不等信号，游戏镜像映射后立即 attach）；
  - `--grace-ms 1000` / `2000`（关闭或绕过 winedevice/Player.log 提前触发，或等自然触发）；
  - 当前默认 6000 对照组；
  - 每组记录 `NTR_READY` vs `NTR_ABORT early override arm failed`、游戏是否存活、
    `driverError.log` 是否出现、hook 日志。注意：先确认 hook 行为与游戏版本匹配。
- 若早期 attach 仍能拿到 `NTR_READY`：说明等待只增加启动延迟，可移除 winedevice/Player.log 门控、
  把默认宽限降为 0 或更小；保留 `--grace-ms` 兼容选项。
- 若早期 attach 失败而稍晚成功：把结论写成 hook 早期挂载的**经验时序要求**（附版本/日志），
  不再引用反作弊驱动/c0000355 因果；调整默认值与文档。
- 若两者都偶发：保持默认 6000ms，并记录两组失败率与复现脚本。
- 验收：至少一组真机 `run -m 1` 到 `NTR_READY`、游戏稳定；选定的默认值与文档/selftest 一致；
  不把未验证的机制写成事实。

### P4. 原生启动器在 Wine/Proton 下的支持边界决策

- 目前 `launcher/main.cpp` 检测到 Wine 就以退出码 4 拒绝。复核只证明"Wine helper 挂起创建
  并恢复游戏"的机制可行，**没有运行过真正的原生启动器二进制**，不能据此直接开放。
- 若后续要改：在临时前缀 + dwproton（steam stub 祖先）下实际运行原生 `.exe`，验证挂起创建 →
  DLL 注入 → bootstrap ready 事件 → 恢复的完整链路，并检查是否出现 `c0000355`/`0x50000018`
  或 hook 日志异常；失败则记录实际日志与原因。
- 若不做该验证：保持退出码 4 与"原生启动器不放进 `dist/proton`"不变，只修正用户提示文字
  （P1）和文档中的"支持边界"表述。不要把 `launcher/inject_main.cpp` 的 attach 工具混同为
  原生挂起启动器。

### P5. 真机集成验证与回归测试

- 现有 `proton/zzz-touch-selftest.sh` 只用合成目标（无 `GameAssembly`，预期 `NTR_ABORT`），
  不能替代真机。后续做：`status` → `run -m 1` → 检查 `NTR_READY`、`zzz-touch-mode.txt`、
  日志与触控/布局实际效果；再跑 `attach` 到已有游戏实例；至少覆盖 ZZZ 3.4.0 + 当前 dwproton。
- 若 P3/P4 改变了行为，把对应检查加入 selftest（纯合成范围内）或新增真机冒烟脚本/清单；
  文档的日志示例与测试断言保持同步。
- 不要提交游戏目录、真实 prefix、日志或临时脚本；测试后在临时前缀内清理。

## 5. 命令与验收（后续会话用）

```bash
# 文档/脚本语法
bash -n proton/zzz-touch-unlocker proton/prefix-session.sh proton/zzz-touch-selftest.sh scripts/build-proton.sh scripts/check-dwproton-touch.sh
git diff --check

# 代码改动后（需要 MinGW-w64、cmake、ninja、系统 dwproton；本轮文档修改未运行）
./scripts/build-proton.sh
./proton/zzz-touch-selftest.sh
./proton/zzz-touch-selftest.sh --keep   # 排查时保留临时目录

# 真机（用临时前缀拷贝，勿动 ~/.local/share/proton-pfx/0 原前缀）
# 见 P3/P4/P5；记录游戏版本、dwproton 版本、完整日志与 NTR verdict
```

判定标准：本轮文档/注释不再包含已被推翻的因果断言；后续每个代码项要有对应的实机/自测证据；
未验证的结论必须保留"未验证"标记，不得重新写成既定事实。

## 6. 新会话接手提示

> 先读仓库 `CORRECTION_PLAN.md` 和 `proton/README.md`；当前任务是执行修正方案中尚未完成的
> P1–P5。先做 P1（输出/测试文案对齐），再根据需求做 P2–P4；任何涉及注入时序或原生启动器
> 开放的改动必须在临时前缀用真机验证，不得改动用户真实前缀与游戏目录，不提交 git 除非用户要求。
