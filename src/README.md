# 本地补丁

`airplay-esp32.tar.gz` 是官方源码包。`compile.sh` 会把它解压到 `build/sources/`，再按文件名顺序应用这里的 `*.patch`。请把后续功能改动提交到补丁文件，解压目录用于构建。

| 补丁 | 范围 |
| --- | --- |
| `01-direct-airplay.patch` | 热点直连、默认 SSID 和接收器名称、热点状态显示 |
| `02-i2s-defaults.patch` | 通用 ESP32-S3 预设的 I²S 引脚默认值 |

## 更新官方源码

1. 执行 `./download.sh` 下载官网当前的 Beta。要复现指定版本，可执行 `./download.sh <完整提交 SHA>`。
2. 执行 `./compile.sh extract`，确认两份补丁仍能应用。源码或补丁变化时，脚本会更新 `build/sources/` 并在下次编译时清理旧缓存。
3. 若上游修改了对应代码，调整冲突的补丁并重新执行 `./compile.sh extract`。
4. 执行 `./compile.sh` 生成整包。日志和固件都在 `build/output/`，成功时末行会显示完整固件路径。
