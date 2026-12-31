# 小猫咪 Mac 原生版（苹果原版）

原生 SwiftUI 版。Release 里是 GitHub Actions 在 macOS 上编译好的 App，
下载解压直接打开，不用第一次打开再编译。

- 下载：https://github.com/wuyaohu806/xiaomaomi-mac-native/releases
- 软件内「仓库地址」按钮和检查更新都指向本仓库，只认 `native-v` 前缀标签。
- 包里不带配置和订阅，打开后自己导入自己的配置。
- 发布：推 `native-v版本号` 标签，或手动运行 workflow 填版本号，
  Actions 自动编译双架构（Intel + Apple 芯片）并发布 Release。
