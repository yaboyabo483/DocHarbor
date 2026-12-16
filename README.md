<div align="center">

<img src="assets/branding/app_icon.png" width="128" alt="DocHarbor"/>

# DocHarbor

**把 GitHub 上的资料库，读成一本书。**

一个可移植的 GitHub 资料库阅读器 · Windows / Android 单代码库

[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Windows%20%7C%20Android-x64%20%2F%20arm64-2B3A8F)](#安装)
[![CI](https://github.com/yaboyabo483/DocHarbor/actions/workflows/ci.yml/badge.svg)](https://github.com/yaboyabo483/DocHarbor/actions/workflows/ci.yml)
[![Tests](https://img.shields.io/badge/tests-107%20passed-2ea44f)](test)
[![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-orange)](LICENSE)

</div>

---

## 这是什么

GitHub 上有大量**以 README 为主体**的资料库：目录靠文件夹，正文靠 Markdown，章节之间靠相对链接互跳。
浏览器里读它们很难受——目录要一层层点、图片经常裂、翻页全靠返回键，弱网时更是寸步难行。

DocHarbor 把这类仓库当成一本书来读：

- **运行时解析**：启动后拉一次全量文件树，自己判断"哪个目录有 README = 一章"，**不硬编码任何目录结构**
- **链接变导航**：把 README 之间的 `./`、`../` 相对链接重建成有向图，自动生成"上一篇/下一篇"和"相关文档"
- **离线可读**：正文、图片落本地，断网照样翻；支持全文搜索
- **两种启动模式**：在线优先（缓存秒开、网络静默替换）或本地优先（不联网也能启动）
- **应用内加速**：不写系统 hosts、不要任何权限，只把 TCP 建连目标换成测速选出的 IP，SNI 与证书校验仍按原域名

不内置任何仓库 —— 第一次启动粘贴一个 GitHub 地址即可开始。

## 特性

### 阅读

- 宽屏三栏（目录 / 正文 max-width 760 / 本文大纲），窄屏抽屉 + 底部五标签
- 长文按标题分块懒加载，500KB 的 README 也只有可视块在树上
- 代码块带复制按钮；表格首列冻结 + 横向滚动
- 相对链接走内部路由；断链灰显并标注"目标缺失"；锚点跳转按 GitHub 规则生成
- 图片点击放大、懒加载、失败占位
- 完整性启发式：字数过少 / 只有标题 / 含 TODO 的文档降饱和 + 角标（可关）
- 收藏、最近阅读、本地笔记、阅读进度记忆（下次打开续读上次那篇）

### 更新与多仓库

- 应用进入书架后闲时检查 GitHub 最新 Release，弹出更新内容；下载前并发探测各镜像前 64KB（约 3 秒），自动选最快链路，慢链路自动切走
- 大于 3 MB 的文件优先镜像下载；超过 8 MB 自动多连接分片并行下载
- 设置 → 离线资料库 → 「一键离线当前仓库」走镜像站下载 GitHub 代码页 ZIP，解压后整库正文、图片、附件全部本地化
- 设置里可手动「检查更新」
- 支持保存多个在线仓库，在设置 → 资料库 → 常用资料库里随时切换或删除；本地缓存不会被删除

### 宽容模式

- 设置里切换：`当前：严格模式 -- 仅显示文章` / `当前：宽容模式 -- 显示所有文件`
- 宽容模式显示完整 GitHub 文件树：目录、子目录、非 README 文件全部可见
- 文本/代码文件（`.java`、`.py`、`.json` 等）直接在应用内以等宽文本查看；图片可预览
- apk / pdf / doc 等二进制文件提示「暂不支持浏览该文件，点击下载到本地查看」
- 目录页支持单文件下载、批量选择下载、整目录（含子目录）一键下载；保存目录可在设置里指定
- 没有 README 的目录也能点开显示文件列表；markdown 里指向不存在的 `目录/README.md` 会回落到该目录，而不是提示断链
- Android 10+ 保存到公共 `Download` 目录；Android 9 及以下首次下载会申请存储权限

### 离线

- 「保存离线副本」支持三档范围（当前文档 / 当前目录 / 全仓库），带体积预估
- 断点续传 + SHA 校验，进度条可后台跑
- SQLite FTS5 全文索引（缺 FTS5 自动降级 LIKE），离线也能搜
- **多个资料库并存**：切换仓库不删除旧的离线内容，设置里可随时切回
- **离线资料库管理**：列出本机已缓存的库（篇数 / 体积 / 分支），可导出为 zip（正文 + 图片 + manifest.json），也可手动删除
- **自动离线库**：打开开关后，进入资料库即在后台下载整库 ZIP 并解压到本地，图片等资源一并离线
- **默认不落盘页面**：自动离线关闭时，阅读正文与图片只放内存，不写本地数据库/附件缓存
- **一键离线阅读**：主页右上角的离线按钮，点一下就不再发任何网络请求

### 加速

- 候选池三来源：站长工具监测点（抓不到就静默降级）、内置官方 IP 段、自定义 hosts 订阅
- 真实测速：TCP×3 取中位数 + TLS 握手 + 真实 HEAD 的 TTFB
  综合延迟 = `0.35·TCP + 0.30·TLS + 0.25·TTFB + 0.10·丢包映射`，丢包 >30% 淘汰
- 测完弹"选择加速节点"：按综合延迟升序，首行标「推荐」并默认选中
- 逐域校验：一个 IP 只覆盖证书 SAN 覆盖得到的域名，其余保持直连
- 熔断：某域名连续失败 3 次自动回到直连 5 分钟

### 容错

- 文件树降级链：Trees API → 分支探测 → Contents 逐层 → HTML 目录页 → 本地快照
- 正文链路：raw → jsDelivr CDN → API raw → 自建镜像
- fork 故障转移：根级条目相似度低于阈值时先弹确认
- GitHub 限流（匿名 60 次/小时）会显式提示，并引导填只读 Token

## 安装

发行包在 [Releases](https://github.com/yaboyabo483/DocHarbor/releases/latest)：
`DocHarbor-1.0.22-windows-x64-portable.zip` / `docharbor-1.0.22.apk`。

### Windows（便携版）

1. 解压发行包到任意目录（**不要**放进 `Program Files`，也不需要管理员权限）
2. 双击 `docharbor.exe`
3. 配置、数据库、图片全部写在该目录的 `data/docharbor/` 下，不写注册表、不写 AppData

### Android

安装 `docharbor-<version>.apk`（arm64-v8a / armeabi-v7a / x86_64 三 ABI 通用包）。

### 首次启动

1. 粘贴一个 GitHub 仓库地址（`https://github.com/owner/repo`，也接受 `owner/repo`）
2. 测速选节点（可跳过，保持直连）
3. GitHub Token（可选；页内有图文教程）
4. 解析目录，完成后进入书架

前四步都可以点「上一步」退回修改。

## 使用

| 想做什么 | 怎么做 |
|---|---|
| 换资料库 | 设置 → 仓库地址（会清空当前缓存索引后重新解析） |
| 提高 API 额度 | 设置 → GitHub Token，内含图文教程（只读 PAT 即可） |
| 换加速节点 | 顶部节点芯片 → 选「推荐」→ 确认使用；或「恢复直连」 |
| 离线保存 | 阅读页右上角下载图标；或「快照」页选范围批量保存 |
| 管理 / 切换离线库 | 设置 → 离线资料库：点一行切换，右侧菜单导出 ZIP 或删除 |
| 自动整库存离线 | 设置 → 离线资料库 → 打开「自动离线库」 |
| 立刻断网阅读 | 主页右上角离线按钮（图钉）；再点一次恢复联网 |
| 搜索 | 搜索页，支持中文分词（FTS5 unicode61） |
| 导入导出配置 | 设置 → 数据与诊断 |

配置文件是单个 JSON（`data/docharbor/config.json`），字段与 `assets/config_schema.json` 对应，损坏会自动回落到默认值。

## 构建

### 0. 环境

| 组件 | 版本 | 说明 |
|---|---|---|
| Flutter | 3.50.x（Dart 3.14） | `flutter --version` 对得上即可 |
| Visual Studio | 2022 + 「使用 C++ 的桌面开发」 | 还必须装 `Microsoft.VisualStudio.Component.Windows11SDK.26100`，只装 `Workload.VCTools` 会在 CMake 阶段报“安装不完整” |
| JDK | 17 | Gradle 需要；`JAVA_HOME` 指向它 |
| Android SDK | platform-tools / platforms;android-36 / build-tools;36.0.0 / ndk;28.2.13676358 / cmake;3.22.1 | 与 `android/app/build.gradle.kts` 一致 |

```bash
flutter doctor -v        # 先确认 Desktop / Android 工具链都绿
flutter pub get
```

### 1. 跑起来（开发）

```bash
flutter run -d windows
flutter run -d <android-device-id>       # adb devices 里看到的那个
```

### 2. Windows 便携版

```powershell
flutter build windows --release --dart-define=DOC_HARBOR_PORTABLE=true
# 产物：build\windows\x64\runner\Release\
# 里面 docharbor.exe + data\ 同目录就是完整便携包；配置/数据库写在 data\docharbor\
```

**两个必须知道的坑**

1. **符号链接**：Flutter 会把插件以 symlink 挂进 `windows/flutter/ephemeral`。
   没有权限时会报 `Building with plugins requires symlink support`。二选一：
   - 开启 Windows「开发者模式」并**重新登录**；
   - 或者用管理员身份跑构建（仓库里的 `scripts\build_windows.ps1` 就是这么做的）。
2. **打包时别带调试残留**：`build\...\Release\data\flutter_assets\` 里可能残留
   `kernel_blob.bin` / `isolate_snapshot_data` / `vm_snapshot_data`（来自早期 debug 构建），
   release 用不到，且会把体积从 13MB 撑到 32MB。`tool/release.py` 已经强制排除。

### 3. Android

```bash
flutter build apk --release                 # 通用包（arm64-v8a / armeabi-v7a / x86_64）
flutter build apk --release --split-per-abi # 三个小包，每个约 20MB
```

Gradle 默认用 debug 签名，只适合自测。要发布就自己生成一把，并且**长期保管**（换签名会导致无法覆盖安装）：

```powershell
keytool -genkeypair -keystore docharbor-release.jks -alias docharbor `
        -keyalg RSA -keysize 4096 -validity 10000 `
        -storepass <密码> -keypass <密码> `
        -dname "CN=DocHarbor, O=DocHarbor, C=CN"

apksigner sign --ks docharbor-release.jks --ks-key-alias docharbor `
               --ks-pass pass:<密码> --key-pass pass:<密码> `
               --out docharbor-signed.apk app-release.apk

apksigner verify --print-certs docharbor-signed.apk
```

> 如果对 APK 做过任何二进制修改（见下面“净化”），必须先 `apksigner sign` 重签，
> 并用 `zipalign -c -P 16 4` 确认 `.so` 仍按 16KB 页对齐——否则 Android 12+ 上
> `dlopen` 会失败，表现同样是黑屏。

### 4. 质量门

```bash
flutter analyze        # 必须 0 issue
flutter test           # 107 个用例，含真 SQLite 集成与渲染断言
```

### 5. 发布前净化（可选，但本项目一直在做）

编译产物里会带构建机的绝对路径（AOT 快照保留了 `dart_plugin_registrant.dart` 的 file URI，
Windows 包还会带 `native_assets.json` 里的 sqlite3.dll 路径）。去掉它们：

```powershell
# Windows：等长替换 app.so 里的路径 + 重写 native_assets.json
python tool\sanitize_build.py --root <项目绝对路径> dist\docharbor-windows

# Android：就地在 APK 里改 libapp.so 并重算 CRC（保持 zip 布局与对齐），之后必须重签
python tool\patch_apk_inplace.py dist\docharbor-android\docharbor-1.0.6.apk --root <项目绝对路径>
apksigner sign --alignment-preserved --ks <keystore> ... --out <signed.apk> <patched.apk>
```

**重要**：这套替换会改掉 Dart 插件注册表自己的 URI，引擎随后找不到注册表 →
`path_provider` 之类的纯 Dart 插件全部失效 → 启动即黑屏。
所以 `lib/main.dart` 里对 Android 显式调了一次 `PathProviderAndroid.registerWith()`，
不要删掉它；新增纯 Dart 插件时也要同样显式注册。

### 6. 打整包并校验

```powershell
python tool\release.py --version 1.0.2 --zip-only    # 生成 dist 里的便携 zip（自动排除运行数据与调试残留）
python tool\check_build.py dist\docharbor-android\docharbor-1.0.6.apk   # 扫机器路径
```

## 架构

```
lib/
├── app/            应用装配、路由（go_router）、主题、动效
├── core/
│   ├── config/     配置模型 + 原子写盘 + 迁移（脏 JSON 不炸）
│   ├── store/      drift(SQLite)：树快照、正文、边、附件、FTS5、测速、同步任务
│   ├── net/        IpOverrideAdapter、Dio 工厂、URL 生成、Token 探测
│   ├── net/github/ Trees / Contents / HTML 兜底 / repo & fork / raw 下载
│   ├── speed/      候选池、Isolate 并发探测、评分与防抖、节点服务
│   ├── parse/      树索引、文档识别、链接解析、锚点、完整性、导航图、HTML 降级
│   ├── source/     源链与降级矩阵
│   ├── sync/       增量同步、离线快照
│   └── boot/       启动编排、预取队列、联网判定
├── domain/models/  纯数据模型
└── features/       shell / reader / tree / search / settings / snapshot / speed / boot
```

三个关键设计：

**1. 域名覆盖不改 URI。** `HttpClient.connectionFactory` 只替换 TCP 建连目标，请求 URI、Host 头、
SNI、证书校验全部保持原域名。实测：只把裸 Socket 交回去、让 dart:io 事后套 TLS，在部分网络下会
`Connection closed before full header`；所以 Adapter 自己做 `TCP→IP` + `SecureSocket.secure(host: 原域名)`。

**2. 解析层零路径常量。** 没有"章节目录"之类的白名单，全部来自运行时规则：
目录里有 README 就是文档节点、根目录散落的 md 也算、只有分组没有 README 的目录不可点击。

**3. 预取即缓存。** 预取结果写的是正文/附件同一套表，命中即秒开，不存在第二条读取路径。

## 测试

```
flutter test   →  107 passed
```

覆盖：锚点生成（含中文与重名）、链接解析（`./` `../` 根路径 大小写 断链 越界）、
测速评分与防抖、目录树构建、完整性启发式、分块、真 SQLite 建表/写入/搜索/同步任务、
内联 HTML 降级（`<strong>` 渲染成真粗体）、取图三链路（含禁 raw 后的兜底）、
Token 打码与配额解析、节点选择框与欢迎页的渲染。

## 免责声明

DocHarbor 只是一个**只读客户端**：不托管、不分发、不修改任何仓库内容，所有正文与图片版权归各自仓库作者。
请遵守所访问仓库的许可协议与当地法律法规。

## 许可证

[PolyForm Noncommercial License 1.0.0](LICENSE) —— **允许个人学习、研究、兴趣项目与非营利组织使用，禁止任何商业用途**。

商业授权请联系仓库维护者。分发本软件或其修改版时，必须保留 `LICENSE` 与 `Required Notice` 声明。
