# ZenOffice iPad 迁移工程

此目录专门面向 **iPad、仅左右横屏**。一个原生 App 包、一个 ZenOffice 图标；Word、表格、PPT、PDF、Markdown 在应用内切换，不分别安装为独立应用。复用桌面图标原始 PNG，未重新设计标志。

**当前是迁移开发版，尚不能称为桌面全部功能 1:1 完成。** 原有渲染器与 UI 从工作区源码构建；Electron 主进程能力按平台逐项移植。未覆盖的操作必须报错，不得以空结果或“保存成功”代替实际实现。

## 已实现的 iPad 平台能力

- iPad-only（设备族 2）、仅左右横屏；配置与运行时均限制方向。
- 原生文件选择、本机文件列表、多文稿标签、共享面板、钥匙串 AI 设置。
- 接收“文件”App，以及通过系统通用控制交付的 Finder 文件拖放。先在文件提供器回调内复制，再导入本机目录，避免临时 URL 失效。原文件不覆盖，重名自动生成新名字。
- 列表显示导入的文件名、类型、大小；点击打开内容。
- 离线复用桌面编辑器；工具栏与选项卡分别横向滚动，支持手势与左右箭头；触控尺寸、弹窗边界和下拉面板位置适配 iPad。
- DOCX/Markdown 文件读写与系统共享；引导式文稿转 PPTX 复用同一生成器。
- PPTX 使用原来的解析、保存与渲染引擎；已接入基础文字/字体修改、背景、页面和部分播放设置。支持组合、取消组合、元素删除、备注和评论。模拟器已验证备注与评论保存后重开。母版、录制及其余桌面操作尚待覆盖。
- XLSX 通过静态链接原有 Rust 引擎读取、公式重算；保存规划从桌面版本生成，浏览器内执行同一 OOXML 修改规则，再原子写回。模拟器已验证单元格修改、保存、重新由原生引擎读取；CSV 导入会建立独立 XLSX，空白表格使用 XLSX 作为保存目标。旧 XLS 转换及完整实机大文件验收尚待完成。
- PDF 页面旋转、删除、重排、批注、表单、印章及元数据复用桌面保存逻辑。原有文字与图片编辑复用 PDFium。已在 iPad Pro 11 英寸（M4）加载 PDF、改写文字并移动及替换原图，保存后验证了正文、图像位置和像素。不能丢弃未支持的修改后返回成功。
- AI 复用原版流式协议与 Markdown/KaTeX 渲染器，URLSession 分块传输；密钥保存在本机钥匙串。模拟 SSE 已验证原版 AI 面板在完成前显示增量文本、Markdown 加粗/代码块、行内和独立 LaTeX 公式；实际 API 调用与 iPad 面板端到端流式也已验证，详见 `docs/AI_MODEL_TESTS_2026-12-03.md`。当前默认判断模型为 microsoft/microsoft-decision-1.1，已验证可用。聊天历史与可选本地问答记忆已接入。其余专用 AI 工具仍需逐项迁移。

兼容性边界：iPad 不提供 Finder 本体；这里只接收系统送达的文件，不浏览 Mac 的目录。`.doc/.ppt` 的外部转换、LibreOffice 自动安装、桌面任意子进程执行不能直接迁移到 iOS。`docs/desktop-contracts.json` 记录桌面预加载接口，作为继续对齐的清单，而不是完成声明。

## 构建

开发机：Apple Silicon Mac、Xcode 及 iPad Simulator、Rust/rustup、XcodeGen、仓库已有 npm 依赖。

```sh
npm ci --prefix ios
npm --prefix ios run build:web
bash ios/scripts/build-native.sh
xcodebuild -project ios/ZenOffice-iPad.xcodeproj -scheme ZenOffice-iPad \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/build CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build
```

表格库通过 C ABI **静态链接**，不在 iPad 上运行 sidecar 进程；构建包含真机 arm64 与 Apple Silicon 模拟器 arm64。生成的 XCFramework 和 Web 资源不提交到源码库，脚本可重新生成。iPad 适配代码位于此目录。PDF 保存和 CSV 转换与桌面共用实现。

```sh
npm --prefix ios run typecheck
cargo test --manifest-path ios/Native/WorkbookEngine/Cargo.toml
node ios/scripts/audit-capabilities.mjs
bash ios/scripts/test-simulator.sh <iPad模拟器UDID>
```

测试脚本退出时移除 `com.genoffice.ipad.uitests.xctrunner`，避免桌面留下第二个“ZenOffice…”测试图标；不会卸载正式 App `com.genoffice.ipad`。实际 Finder → 通用控制跨设备拖放仍须用 Mac 与真实 iPad 联机验收；模拟器覆盖文件提供器回调、复制、列表打开及方向限制。

真机安装需要本机 Apple 开发账户对应的 iOS 配置文件。当前未上传 App Store、未声明通过 App Review；macOS Developer ID 公证不适用于 iPad。
