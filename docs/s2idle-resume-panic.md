# s2idle 恢复后内核 panic（黑屏 + 大写锁定规律闪烁）排查记录

2026-12-21 记录。红米笔记本（redmi，Ryzen 7 6800H / Rembrandt，内核 `7.3.8-zen1`）在一次约
3 小时 12 分的 s2idle 挂起唤醒后黑屏，大写锁定键规律闪烁。

## 现象与定性

- 大写锁定规律闪烁是内核 panic 后的 `panic_blink`（i8042 键盘 LED 闪烁）；黑屏是因为 panic
  发生在 `PM: suspend exit` 后不到 1 秒（`21796.495` → `21797.418`），显示管线来不及重新点亮。
- 因此不是“恢复卡住”，而是恢复完成后立刻内核致命异常。

## 现场证据

- pstore oops（systemd-pstore 将同一份 Oops 拆成多段，落在 `/var/lib/systemd/pstore/`；
  跨重启读取需 root 复制后查看）：

  ```text
  PM: suspend entry (s2idle)            [10250.351606]
  ACPI: EC: interrupt unblocked         [21794.251029]
  PM: suspend exit                      [21796.495513]
  BUG: unable to handle page fault for address: fffffffffffffffe   [21797.418872]
  #PF: supervisor read access in kernel mode
  #PF: error_code(0x0000) - not-present page
  CR2: fffffffffffffffe
  RIP: 0010:rcu_sched_clock_irq+0x4f0/0xa40
  CPU: 3 PID: 0 Comm: swapper/3
  Kernel panic - not syncing: Fatal exception in interrupt
  ```

- 崩溃路径：`cpuidle_enter_state`（空闲被打断）← `hrtimer_interrupt` ← `tick_nohz_handler`
  ← `update_process_times` ← `rcu_sched_clock_irq`。
- 用同版本 vmlinux 反汇编核对：`rcu_sched_clock_irq+0x4f0` 是内联 `rcu_pending` 中的
  `je`（`test $0x3,%dl` 之后判断 `gp_in_progress` 的跳转），**不是访存指令**，却报了数据读取
  缺页（CR2=-2、error_code=0）。寄存器与该路径吻合（`nmi_nesting=0x4000000000000002` 是打断
  非 RCU-idle 上下文的正常值，`gp_seq=0x355730` 低两位 0 表示无进行中的宽限期）。

## 结论与未决项

- 故障不在 RCU 代码逻辑本身；该签名说明 s2idle 恢复后 CPU/内核执行状态出现静默损坏（页表、
  固件恢复状态或设备 DMA 等），在恢复后第一次时钟中断处爆出。
- 已排除：AMD TLBI Erratum #1718（本机 CPU 不支持 INVLPGB/TLBSYNC）、KVM nSVM 页错误、
  resume hang。`snd_pci_acp6x ... ACP: MSI unexpectedly enabled after resume` 在成功恢复的
  那次启动（12-20 23:52）同样出现，是驱动的常规规避日志，不是触发点。
- 本机 `/sys/power/mem_sleep` 只有 `s2idle`，无法改用 S3。微码已由 initrd 提前更新到
  `0xa404108`；BIOS 为 2024-02-27 的 `RMARB4B1P1111`。
- 目前仅出现一次；此前多次 s2idle（含启用 `scx_bpfland` 时）恢复正常。若复发，优先做 A/B：
  1. 临时关闭 `services.scx-loader`（[boot.nix](../modules/nixos/hardware/boot.nix)），
     尤其是 bpfland 在 suspend 前被 unregister 重新 enable 的场景；
  2. 临时把 `boot.kernelPackages` 从 `linuxPackages_zen` 换到 LTS（6.18.x）；
  3. 关注小米是否放出更新的 BIOS。

## 已加入的诊断配置

[boot.nix](../modules/nixos/hardware/boot.nix) 的 `boot.kernelParams` 增加了
`panic_print=0x1`：panic 时打印所有任务状态，便于区分 panic 时刻是哪个 CPU/任务状态异常。

- 位定义：bit0 tasks、bit1 mem、bit2 timers、bit3 locks、bit4 ftrace、bit5 replay、
  bit6 all_bt、bit7 blocked_tasks（需要更多信息时可改 0x7f 等，但输出量很大，可能挤掉
  pstore 中更早的日志）。
- 7.3 起 `panic_print` 被标记 deprecated，等价新参数为 `panic_sys_info=tasks`；仍用旧写法是为了
  回退 LTS 内核排查时同样生效。

## 下次复发时的采集步骤

1. 重启后把 pstore 复制到可读目录（root 权限）：

   ```sh
   sudo sh -c 'mkdir -p /tmp/pstore-dump && cp -a /var/lib/systemd/pstore /tmp/pstore-dump/ && chmod -R a+rX /tmp/pstore-dump'
   ```

2. 合并查看所有 `dmesg.txt`（`ls -R /tmp/pstore-dump` 找对应时间的目录），重点找
   `BUG:` / `Oops` / `Kernel panic` / `panic_print` 打印的任务列表。
3. 用 `journalctl -k -b <n>` 对照前一次启动的 suspend entry/exit 时间线，区别“挂起多久、
   是否 bpfland 状态变化、是否纯 s2idle”。
