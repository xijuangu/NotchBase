# 安装别人分享的模块

[首页](../README.md) · [使用指南](USAGE.md) · [开发模块](MODULES.md)

**先看看你拿到的是什么。**

| 想用的模块 | 怎么装 |
| --- | --- |
| 随附的九个模块，例如「专注计时」 | 在「设置 → 模块与页面」打开开关。移除过的卡片从「已移除」选回，立即启用。无需下载。 |
| 作者分享的 Swift 源码或源码压缩包 | 解压后按下方步骤编进个人版。首次尝试可以用仓库自带的「字符统计」练习。 |
| 只有插件二进制或另一个 `.app` | NotchBase 目前不支持运行时加载插件。请向作者索取兼容版本的源码和注册语句。 |

**只编入你信任的源码。** 模块与应用共享进程和访问权限，启动时就可能执行代码。停用开关不能隔离代码。先核对作者、支持的版本、所需权限和用途，不确定时保留标准版。

## 1. 准备一份源码

在 macOS 14 或更高版本上准备 Swift 6、macOS SDK、Git 和 Python 3。可使用带这些工具的 Xcode 或命令行工具。打开「终端」，在准备存放项目的目录运行以下命令。已有对应版本源码时，直接进入含有 `scripts/`、`SDK/` 的项目根目录。

```bash
git clone --depth 1 --branch v1.6.0 https://github.com/xijuangu/NotchBase.git NotchBase-personal
cd NotchBase-personal
```

## 2. 放入模块并注册

### 已经拿到别人分享的模块

1. 运行 `mkdir -p LocalModules/Sources` 和 `open LocalModules/Sources`，在访达中打开个人模块目录。
2. 把作者标明的模块 `.swift` 文件放在这里，可以按模块分文件夹。构建会递归编译其中所有 `.swift` 文件。请把 `Package.swift`、测试、旧版备份留在外面。若依赖额外库或资源，请先确认作者提供了适用的构建说明。
3. 用纯文本编辑器打开或新建 `LocalModules/Sources/LocalModules.swift`。首次使用可复制下方内容，把示意的 `WeatherCard()` 换成作者提供的实际构造方法。**已有此文件时，只在原来的 `register(in:)` 内新增作者的注册行**，保留其他模块。

```swift
@MainActor
enum LocalModules {
    static func register(in registry: ModuleRegistry) {
        registry.register(WeatherCard())
    }
}
```

完成后直接去第 3 步。

### 想先试试「字符统计」

在首次创建个人版的源码目录中运行下方命令。它会复制[示例源码](../Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift)并创建注册文件，不覆盖同名文件。如果注册文件已存在，手动把 `registry.register(SelectionCard())` 加进原有的 `register(in:)` 即可，每个模块只注册一次。

```bash
mkdir -p LocalModules/Sources
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Sources/
(
  set -C
  cat > LocalModules/Sources/LocalModules.swift <<'SWIFT'
@MainActor
enum LocalModules {
    static func register(in registry: ModuleRegistry) {
        registry.register(SelectionCard())
    }
}
SWIFT
)
```

## 3. 构建并启用

在项目根目录运行下方命令。首次构建会下载固定版本的依赖，成功后在 `build/local/` 生成临时签名的个人版，已安装的应用不会被替换。

```bash
./scripts/build_app.sh --local
```

保存临时内容、检查运行中的终端命令，然后从菜单栏**退出**正在运行的 NotchBase。两种版本共用偏好，同一时间只能运行一个实例。接着打开刚生成的应用。

```bash
open build/local/NotchBase.app --args --settings
```

在「通用 → 关于」确认显示「个人版」，回到「模块与页面」查找卡片并打开开关。若安装了「字符统计」，在设置窗口按 ⌘K，选择「字符统计 → 输入文字…」，输入 `你好` 并点「统计」。看到 **2 个字符** 即表示安装成功。

## 更新、停用与移除

- **更新模块**　先把旧源码备份到 `LocalModules/Sources/` 外，换入新版，核对注册语句，再重复第 3 步。更新 NotchBase 时保留整个 `LocalModules/`，用兼容的新源码重新构建。
- **临时不用**　在「模块与页面」关闭开关即可。按上面方式注册的共享模块仍包含在个人版中。
- **从个人版移除**　删掉对应的注册行，把该模块的源码移出 `LocalModules/Sources/`，重新构建并重开。此操作不自动清除已保存的数据。若希望停用全部个人模块，也可直接退出个人版，打开标准版。
- **找不到模块**　先确认启动的是刚生成的个人版。再检查注册行、模块 ID 是否重复，以及文件是否真的以 `.swift` 结尾。编译提示找不到类型时，请向作者确认构造方法、依赖和适配版本。
