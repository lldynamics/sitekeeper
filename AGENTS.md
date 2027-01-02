# 工地掌柜验证

- 只构建时使用 `scripts/release/preflight.sh --skip-tests`。完整预检使用 `scripts/release/preflight.sh`，一键发布检查使用 `scripts/release/one_click_release_check.sh`。
- UI 冒烟使用 `scripts/release/run_ui_smoke.sh --device-family iphone` 或 `--device-family ipad`。这些入口自动接入主共享池，禁止重置设备。其他模拟器命令通过 `scripts/release/run_shared_simulator.sh` 执行，已有会话复用原锁。
