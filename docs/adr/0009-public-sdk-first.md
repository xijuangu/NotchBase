# 0009　官方模块先通过公开 SDK 验证

采纳 · [双端规格](https://github.com/xijuangu/NotchBase/issues/55) · [独立构建](https://github.com/xijuangu/NotchBase/issues/56)

## 背景

随应用编译的代码能直接访问底座内部类型。只编译应用会掩盖外部作者遇到的缺口。[0007](0007-bundled-native-packages.md) 已经让两端的 AI 额度从同一份源码生成随附版和独立包。

## 选择

新增或重写的官方模块均采用这条开发路径。模块只能依赖公开 SDK 和平台公开接口。底座负责注册、安装、授权与公共交互。开发者先用独立模块复现缺口，按 [0001](0001-native-module-capabilities.md) 和 [0002](0002-module-requirements.md) 补齐公开能力、最低版本和兼容验证，交付外装示例及文档后再接入官方模块。

## 后果

每个新模块都要能在应用工程之外用解压的开发包构建。是否另行发布独立包仍按分发方案决定。[0010](0010-sdk-module-migration.md) 将这条规则扩展到全部随附模块。验证命令见[随附模块清单](../SDK-PARITY.md)。编译可以发现静态依赖，评审和标准版实测还要检查动态调用、条件分支与用户数据迁移。
