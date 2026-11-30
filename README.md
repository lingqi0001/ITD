# Todo — iOS

SwiftUI 原生 iOS 版，从 Android `todo` 模块移植。底部 TabView 分为：提醒事项、日历、倒数日、四象限、计时器。控件全部使用 iOS 原生组件。

## 打开与运行

1. 在 Mac 上用 **Xcode 16+** 打开 `ios/TodoReminders.xcodeproj`。
2. 选择 `TodoReminders` target → Signing & Capabilities 里选你的 Team（Bundle ID 默认 `com.todo.app.ios`）。
3. 选模拟器或真机，⌘R 运行。最低系统 iOS 17。

工程使用 Xcode 16 的「文件夹同步」(`PBXFileSystemSynchronizedRootGroup`)，`TodoReminders/` 里新增的文件会自动加入编译，无需手动改工程文件。

> 代码是在 Windows 上写的，**尚未经过编译**。第一次构建预计会有少量类型 / API 报错需要修。

## 唯一开发源

`Glasmio/ios/TodoReminders/` 是 iOS 代码的唯一开发源。所有 iOS 功能修改先在这里完成并推送 `Todo`；确认后，再将整个 `TodoReminders/` 目录同步到根目录的 `ITD/TodoReminders/`，由 ITD 工程构建 `.ipa`。不要直接在 ITD 中开始新功能，以免两份代码再次分叉。

## 目录

```
TodoReminders/
  App/                  入口、RootTabView、导航路由
  Models/               Reminder / ReminderList / SmartList / RepeatEngine（重复规则计算）
  Store/                ReminderStore（JSON 持久化）、NotificationScheduler（本地通知）
  Support/              日期格式化
  Views/                提醒事项：Home、List、Editor、Lists
  Features/
    Calendar/           月 / 日 / 列表视图、事件编辑、日历管理、ICS 订阅、节假日
    Countdown/          倒数日列表、详情卡片、编辑、关联提醒事项
    Quadrant/           四象限（艾森豪威尔矩阵），拖拽换象限
    Timer/              倒计时、秒表、间隔训练、皮肤与配色
      Faces/            计时器皮肤（TimerFaceContract 定义统一接口）
  zh-Hans.lproj/        中文本地化
```

## 数据文件（App 的 Documents 目录）

| 文件 | 内容 | 对应 Android |
|---|---|---|
| `reminders.json` | 列表与提醒事项 `{"version":2,"lists":[...]}` | `UserListStore` |
| `calendar.json` | 日历与事件 | `CalendarPayload` |
| `countdowns.json` | 倒数日 `{"reminders":[...],"meta":[...]}` | `CountdownStore` |

字段名、枚举值、毫秒时间戳、ARGB 颜色均与 Android 一致，方便备份互导。计时器设置存在 UserDefaults（`timer.*`）。

## 计时器皮肤状态

`Faces/TimerFaceStubs.swift` 里的 13 个皮肤目前是占位，统一显示「经典」表盘。真正的翻译按 Android 源文件逐个函数移植到 SwiftUI `Canvas`：

| 皮肤 | Android 源文件 |
|---|---|
| 机械旋钮、沙漏 | `TimerFaces.kt` |
| 旋转光盘、翻页钟 | `TimerFacesRetro.kt` |
| 扇形、罗盘 | `TimerFacesPie.kt` |
| 时间圆盘、4 种弧形仪表 | `TimerFacesGauge.kt` |
| 像素闹钟、水球、像素运动、液晶闹钟、像素马桶 | `TimerFacesNovelty.kt` |

写好一个皮肤后，删掉 stub 文件里对应的 struct 即可（签名见 `TimerFaceContract.swift`）。

## 暂未移植

- 提醒事项：共享、云同步（模型字段保留透传，不丢数据）；购物清单已支持按常见商品名称自动分区
- 日历：生日导入（需要通讯录权限说明）、年 / 周视图、时间轴拖拽改时间
- 倒数日：生日导入、日历事件导入、计时器联动
- 四象限：日历事件
- 计时器：13 个皮肤（见上）、像素风 UI、计时关联提醒（TimerLink）、全屏模式
