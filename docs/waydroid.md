# Waydroid 运行时初始化

`modules/nixos/virtualization/waydroid.nix` 只负责声明式部分（`virtualisation.waydroid.enable`
与 `wl-clipboard`）。下面这些是运行期一次性操作，无法由 Nix 配置表达，故单独成文。

## 启动

```bash
sudo waydroid init
sudo systemctl start waydroid-container
sudo journalctl -u waydroid-container
waydroid session start
```

## ARM 兼容层（libhoudini）与状态栏

参考 <https://nixos.wiki/wiki/WayDroid> 与 <https://github.com/casualsnek/waydroid_script>。
仓库约定临时 Python 用 `uv`（见 AGENTS.md），不要用脚本自带的 pip/venv 流程：

```bash
git clone https://github.com/casualsnek/waydroid_script
cd waydroid_script
uv venv
uv pip install -r requirements.txt
sudo .venv/bin/python3 main.py install libhoudini
sudo .venv/bin/python3 main.py hack hidestatusbar
waydroid prop set persist.waydroid.multi_windows true
waydroid prop set persist.waydroid.fake_touch com.hypergryph.arknights
waydroid prop set persist.waydroid.cursor_on_subsurface true
sudo mount --bind ~/Downloads ~/.local/share/waydroid/data/media/0/Download
```
