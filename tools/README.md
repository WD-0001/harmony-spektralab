# tools/

构建与同步脚本。**只有一个是你需要的**：`build.sh`。

## 我只要编译 → `build.sh`

```bash
cp build-profile.example.json5 build-profile.json5   # 填签名六项
bash tools/build.sh            # debug HAP
bash tools/build.sh release    # release APP（上架包）
```

仓库里已经带了编译所需的一切：引擎源码（`entry/src/main/cpp/engine/`）、
34 个预编译 SPIR-V（`rawfile/engine/vulkan/`）、24 MB 烘焙数据与 34 个胶片/相纸
profile（`rawfile/engine/`）。**不需要**上游 SpektraLab 源码，也不需要跑下面任何
一个 `sync_*` 脚本。

DevEco Studio 的位置按这个顺序找：

1. `DEVECO_HOME` 环境变量
2. 仓库根目录的 `.deveco-home`（一行，只写安装路径；该文件被 `.gitignore` 排除）
3. 常见安装位置（`C:/Program Files/Huawei/DevEco Studio` 等）

所以最省事的做法是建一个 `.deveco-home`：

```bash
echo '/c/Program Files/Huawei/DevEco Studio' > .deveco-home
```

## 想跟进上游 → `sync_upstream.sh`

需要另外 clone 一份上游源码：

```bash
git clone https://github.com/JamesQiu2005/SpektraLab.git
SPEKTRA_UPSTREAM=/path/to/SpektraLab bash tools/sync_upstream.sh
```

它依次做三件事，三个脚本也可以单独跑：

| 脚本 | 作用 | 需要上游 |
|---|---|---|
| `sync_engine.sh` | 镜像 `src/core`、`src/pipeline`、`src/gpu`、`include/`、`third_party/volk`，然后重放补丁 | 是 |
| `build_shaders.sh` | `src/shaders/vulkan/*.comp` → 34 个 SPIR-V | 是 |
| `sync_resources.sh` | 烘焙数据、profile、许可证文本进 `rawfile/engine/` | 是 |
| `apply_patches.py` | 补丁清单本身，由 `sync_engine.sh` 调用，也可单独指定目录跑 | 否 |

跑完记得 `git diff`：上游的行为变化会直接改变渲染结果，这不是纯机械同步。

## 补丁机制

`entry/src/main/cpp/engine/` 是**上游源码 + 最小补丁**的镜像，不是手改过的副本。
所有改动都写在 `apply_patches.py` 的 `PATCHES` 列表里，每次同步后重新施加。

这样做的好处：上游改了补丁所在的位置时，匹配失败会**直接报错**，而不是静默
覆盖成半新半旧的状态。补丁清单与每处改动的理由也见根目录 `NOTICE.md` 第 4 节
（GPL-3.0 §5(a) 要求的修改声明）。

## 不在仓库里的脚本

`shot.sh`（模拟器截图助手）被 `.gitignore` 排除：它写死了本机 DevEco 安装路径和
截图输出目录，对别人没用。
